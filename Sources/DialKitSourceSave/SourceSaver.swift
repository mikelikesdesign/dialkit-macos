import Foundation
import DialkitmacOSCore
import DialkitmacOSProtocol
import SwiftParser
import SwiftSyntax

// Ported from dialkit-ios's dialkit-save helper (Tools/DialKitSave). On macOS the
// inspector already runs on the Mac that holds your source, so it writes the
// values itself instead of asking a helper.

/// What to write: the panel's declaration site and the values that differ from it.
public struct SourceSaveRequest: Sendable {
    public var file: String?
    public var line: Int?
    public var type: String?
    public var edits: [DialKitSourceEdit]

    public init(file: String?, line: Int?, type: String?, edits: [DialKitSourceEdit]) {
        self.file = file
        self.line = line
        self.type = type
        self.edits = edits
    }
}

/// One property that was written, or skipped and why.
public struct SourceSaveResult: Equatable, Sendable {
    /// The top-level key the result belongs to, so the panel knows what was written.
    public var key: String
    /// The property path that was written or skipped, such as `style.cornerRadius`.
    public var path: String
    public var saved: Bool
    public var reason: String?
    // Clip names can contain dots and scalar tracks use a shorthand initializer.
    // Keep the Codable path separate from the display path.
    fileprivate var components: [String] = []
    fileprivate var file: URL?

    fileprivate func under(_ prefix: [String]) -> Self {
        var result = self
        result.components = prefix + components
        return result
    }

    public init(key: String, path: String, saved: Bool, reason: String? = nil) {
        self.key = key
        self.path = path
        self.saved = saved
        self.reason = reason
    }
}

/// Limits, so a bad request can't make the saver do unbounded work.
public enum SourceSaveLimits {
    public static let edits = 500
    public static let fileBytes = 2_000_000
    public static let projectFiles = 20_000
}

/// Writes tuned DialKit values into Swift source.
///
/// For each changed property it looks, in order, at:
/// 1. a labeled argument in the panel's `initial:` value, such as `CardModel(cornerRadius: 24)`;
/// 2. the property's default in the model's declaration, such as `var cornerRadius = 24.0`.
///
/// It only ever replaces a literal (number, Bool, string) or a DialSpring / DialTransition
/// value with another one, so the rest of the file is left exactly as it was.
public final class SourceSaver {
    public let root: URL
    private let roots: [URL]
    private let authorized: @Sendable () -> Bool
    private let fileManager = FileManager.default

    /// Directories that never hold your own source.
    static let skippedDirectories: Set<String> = [
        ".build", "build", "DerivedData", "Pods", "Carthage", "node_modules", "SourcePackages", "checkouts"
    ]

    public init(root: URL) {
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
        self.roots = [self.root]
        self.authorized = { true }
    }

    package init(grant: DialKitSaveGrant, authorized: @escaping @Sendable () -> Bool) {
        // Never re-resolve a registered root to a new symlink target.
        self.roots = grant.roots.map(\.url)
        self.root = grant.project.url.deletingLastPathComponent()
        self.authorized = authorized
    }

    public struct Outcome: Sendable {
        public var results: [SourceSaveResult]
        /// Files written, relative to the root.
        public var files: [String]
        /// The panel's file isn't inside the root folder.
        public var outsideProject = false

        package func savedEdits(from edits: [DialKitSourceEdit]) -> [DialKitSourceEdit] {
            let byKey = Dictionary(grouping: results.filter(\.saved), by: \.key)
            return edits.compactMap { edit in
                guard let written = byKey[edit.key] else { return nil }
                var saved = edit
                if !written.contains(where: { $0.components.isEmpty }) {
                    saved.savedPaths = written.map(\.components)
                    // Also send the merged value for agents predating savedPaths.
                    saved.new = saved.applying(to: edit.old)
                }
                return saved
            }
        }
    }

    // MARK: - Applying a request

    public func apply(_ request: SourceSaveRequest) -> Outcome {
        guard authorized() else { return Outcome(results: [], files: [], outsideProject: true) }
        guard request.edits.count <= SourceSaveLimits.edits else {
            return Outcome(results: request.edits.map {
                SourceSaveResult(key: $0.key, path: $0.key, saved: false, reason: "too many changes")
            }, files: [])
        }
        let edits = request.edits
        let session = Session(saver: self)
        var results: [SourceSaveResult] = []

        let runtime = Self.typePath(request.type ?? "")
        var typeName = runtime?.name ?? ""
        // Reflection includes the module. Local types may include synthetic
        // context names which don't appear in source.
        let runtimeScopes = runtime?.qualifier
        var modelQualifier = runtimeScopes.map { Array($0.dropFirst()) }
        if request.type?.contains("(") == true { modelQualifier = nil }
        var siteFile: ParsedFile?
        var initialCall: FunctionCallExprSyntax?
        var timeline: ExprSyntax?
        var initialProblem: String?

        // Only write for a real panel: the request must point at a DialPanelState call in a
        // Swift file under the root, and only that panel's model type can be edited. This keeps
        // a request from changing literals in arbitrary types elsewhere in the project.
        if let path = request.file {
            guard path.hasPrefix("/"), !path.utf8.contains(0), !path.split(separator: "/").contains("..") else {
                return Outcome(results: [], files: [], outsideProject: true)
            }
            let url = URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL
            if !contains(url) {
                return Outcome(results: [], files: [], outsideProject: true)
            } else if let parsed = session.parsed(url) {
                siteFile = parsed
                let sites = Self.panelCalls(in: parsed, line: request.line ?? 0)
                if sites.count > 1 {
                    initialProblem = "multiple panels at \(url.lastPathComponent):\(request.line ?? 0). Put each declaration on its own line and rebuild"
                } else if let call = sites.first, call.calledExpression.trimmedDescription.split(separator: ".").last == "DialTimelineState" {
                    timeline = call.arguments.first { $0.label?.text == "clips" }?.expression
                    if timeline == nil { initialProblem = "missing timeline clips" }
                } else if let call = sites.first {
                    if let initial = call.arguments.first(where: { $0.label?.text == "initial" })?.expression
                        .as(FunctionCallExprSyntax.self), Self.isInitializer(initial) {
                        initialCall = initial
                        // Check both the generic argument and the actual constructor.
                        // A matching leaf name alone cannot distinguish Old.Config from New.Config.
                        for name in Self.modelTypes(of: call, initial: initial) {
                            guard let declared = Self.typePath(name),
                                  typeName.isEmpty || declared.name == typeName else {
                                initialProblem = "the panel's model type changed. Rebuild before saving"
                                break
                            }
                            typeName = declared.name
                            if let scopes = declared.qualifier {
                                if let expected = modelQualifier, scopes != expected && scopes != runtimeScopes {
                                    initialProblem = "the panel's model type changed. Rebuild before saving"
                                    break
                                }
                                if modelQualifier == nil { modelQualifier = scopes }
                            }
                        }
                    } else {
                        initialProblem = "the panel's initial value isn't a model initializer, so DialKit can't tell where to write"
                    }
                } else {
                    initialProblem = "couldn't find the DialPanelState call at \(url.lastPathComponent):\(request.line ?? 0)"
                }
            } else {
                initialProblem = "couldn't read \(url.lastPathComponent)"
            }
        } else {
            initialProblem = "the panel didn't say where it was created"
        }

        for edit in edits {
            if let initialProblem {
                results.append(SourceSaveResult(key: edit.key, path: edit.key, saved: false, reason: initialProblem))
                continue
            }
            if let timeline, let file = siteFile {
                results += session.writeTimeline(edit.new, old: edit.old, into: timeline, in: file, key: edit.key, path: edit.key, root: true)
                continue
            }
            if let initialCall, let file = siteFile,
               let argument = initialCall.arguments.first(where: { $0.label?.text == edit.key }) {
                results += session.write(edit.new, old: edit.old, into: argument.expression, in: file,
                                         typeHint: nil, key: edit.key, path: edit.key)
                continue
            }
            guard !typeName.isEmpty else {
                results.append(SourceSaveResult(key: edit.key, path: edit.key, saved: false, reason: "the panel didn't say which model type it uses"))
                continue
            }
            results += session.writeDefault(edit.new, old: edit.old, property: edit.key, ofType: typeName,
                                            preferring: siteFile, key: edit.key, path: edit.key,
                                            qualifier: modelQualifier, context: initialCall)
        }

        let written = session.commit()
        let failedWrite = written.failed
        if !failedWrite.isEmpty {
            results = results.map { result in
                guard result.saved, let file = result.file, failedWrite[file] != nil else { return result }
                return SourceSaveResult(key: result.key, path: result.path, saved: false, reason: failedWrite[file])
            }
        }
        return Outcome(results: results, files: written.files.map(relativePath))
    }

    // MARK: - Files

    func contains(_ url: URL) -> Bool {
        let path = url.path
        guard path.hasSuffix(".swift"), !path.utf8.contains(0),
              let base = roots.first(where: { path.utf8.starts(with: ($0.path + "/").utf8) }) else { return false }
        let components = path.dropFirst(base.path.count + 1).split(separator: "/")
        return !components.contains { $0.hasPrefix(".") || Self.skippedDirectories.contains(String($0)) }
    }

    func relativePath(_ url: URL) -> String {
        guard url.path.hasPrefix(root.path + "/") else { return url.path }
        return String(url.path.dropFirst(root.path.count + 1))
    }

    func read(_ url: URL) -> String? {
        guard contains(url), let bytes = try? SourceFile(url: url).read() else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    /// All explicitly configured folders share a single lookup budget.
    func swiftFiles() -> [URL] {
        var files: [URL] = []
        var seen = Set<URL>()
        for folder in roots {
            guard authorized(), let enumerator = fileManager.enumerator(
                at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator {
                if Self.skippedDirectories.contains(url.lastPathComponent) ||
                    (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != false {
                    enumerator.skipDescendants()
                    continue
                }
                let file = url.standardizedFileURL
                guard contains(file), seen.insert(file).inserted else { continue }
                files.append(file)
                if files.count >= SourceSaveLimits.projectFiles { return files }
            }
        }
        return files
    }

    fileprivate func replace(_ url: URL, data: Data, original: String) throws {
        try SourceFile(url: url).replace(with: data, ifUnchanged: Data(original.utf8)) {
            self.contains(url) && self.authorized()
        }
    }

    // MARK: - Syntax helpers

    // Dots in generic arguments are not scopes of the model itself.
    static func typePath(_ type: String) -> (name: String, qualifier: [String]?)? {
        var depth = 0
        var path = ""
        for character in type {
            if character == "<" { depth += 1 }
            else if character == ">" { depth -= 1 }
            else if depth == 0 { path.append(character) }
            if depth < 0 { return nil }
        }
        let parts = path.split(separator: ".").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard depth == 0, let name = parts.last else { return nil }
        return (name, parts.count > 1 ? Array(parts.dropLast()) : nil)
    }

    // A factory's arguments need not map to properties of the resulting value.
    static func isInitializer(_ call: FunctionCallExprSyntax) -> Bool {
        let called = call.calledExpression.trimmedDescription
        if called.hasPrefix(".") { return called == ".init" }
        if called.hasSuffix(".init") { return true }
        return typePath(called)?.name.first?.isUppercase == true
    }

    static func modelTypes(of call: FunctionCallExprSyntax, initial: FunctionCallExprSyntax) -> [String] {
        var names: [String] = []
        let annotation = call.parent?.as(InitializerClauseSyntax.self)?.parent?
            .as(PatternBindingSyntax.self)?.typeAnnotation?.type.trimmedDescription
        for panel in [call.calledExpression.trimmedDescription, annotation].compactMap({ $0 }) {
            if let open = panel.firstIndex(of: "<"), let close = panel.lastIndex(of: ">"), open < close,
               panel[..<open].split(separator: ".").last == "DialPanelState" {
                names.append(String(panel[panel.index(after: open)..<close]))
            }
        }
        let called = initial.calledExpression.trimmedDescription
        let name = called.hasSuffix(".init") ? String(called.dropLast(5)) : called
        if !name.isEmpty && name != "Self" { names.append(name) }
        return names
    }

    /// A multi-line call can report the line of its last argument on some toolchains.
    static func panelCalls(in file: ParsedFile, line: Int) -> [FunctionCallExprSyntax] {
        let finder = CallFinder(viewMode: .sourceAccurate)
        finder.walk(file.tree)
        let converter = SourceLocationConverter(fileName: file.url.path, tree: file.tree)
        return finder.calls.filter {
            $0.startLocation(converter: converter).line <= line && $0.endLocation(converter: converter).line >= line
        }
    }
}

// MARK: - One request's work

struct ParsedFile {
    let url: URL
    let text: String
    let tree: SourceFileSyntax
}

private struct Replacement {
    let start: Int
    let end: Int
    let text: String
}

private final class Session {
    let saver: SourceSaver
    private var cache: [URL: ParsedFile] = [:]
    private var replacements: [URL: [Replacement]] = [:]
    private var projectFiles: [URL]?
    private var typeCache: [String: TypeLookup] = [:]

    init(saver: SourceSaver) {
        self.saver = saver
    }

    func parsed(_ url: URL) -> ParsedFile? {
        if let cached = cache[url] { return cached }
        guard let text = saver.read(url) else { return nil }
        let file = ParsedFile(url: url, text: text, tree: Parser.parse(source: text))
        cache[url] = file
        return file
    }

    // MARK: Finding a type's declaration

    enum TypeLookup {
        case found(ParsedFile, MemberBlockSyntax)
        case missing
        case ambiguous([String])
    }

    // An unqualified name can refer to a type declared in an enclosing
    // scope (including an extension in a different file), then at top level.
    func lookup(type name: String, preferring preferred: ParsedFile?, qualifier: [String]?,
                context: FunctionCallExprSyntax?) -> TypeLookup {
        if let qualifier { return lookup(type: name, preferring: preferred, in: qualifier) }
        var scope: [String] = []
        var ancestor = context?.parent
        while let node = ancestor {
            if let type = node.as(StructDeclSyntax.self) { scope.insert(type.name.text, at: 0) }
            if let type = node.as(ClassDeclSyntax.self) { scope.insert(type.name.text, at: 0) }
            if let type = node.as(EnumDeclSyntax.self) { scope.insert(type.name.text, at: 0) }
            if let ext = node.as(ExtensionDeclSyntax.self) {
                scope.insert(contentsOf: ext.extendedType.trimmedDescription.split(separator: ".").map(String.init), at: 0)
            }
            ancestor = node.parent
        }
        while !scope.isEmpty {
            let result = lookup(type: name, preferring: preferred, in: scope)
            if case .missing = result { scope.removeLast() } else { return result }
        }
        return lookup(type: name, preferring: preferred, in: [])
    }

    func lookup(type name: String, preferring preferred: ParsedFile?, in qualifier: [String]) -> TypeLookup {
        let cacheKey = (qualifier + [name]).joined(separator: ".")
        if let preferred, let members = Self.members(of: name, in: preferred.tree, qualifier: qualifier), members.count == 1 {
            return .found(preferred, members[0])
        }
        if let cached = typeCache[cacheKey] { return cached }
        if projectFiles == nil { projectFiles = saver.swiftFiles() }
        var matches: [(ParsedFile, MemberBlockSyntax)] = []
        for url in projectFiles ?? [] {
            // Cheap filter before parsing.
            guard let text = saver.read(url),
                  text.contains(name),
                  let file = parsed(url),
                  let members = Self.members(of: name, in: file.tree, qualifier: qualifier) else { continue }
            matches += members.map { (file, $0) }
        }
        let result: TypeLookup
        switch matches.count {
        case 0: result = .missing
        case 1: result = .found(matches[0].0, matches[0].1)
        default: result = .ambiguous(matches.map { saver.relativePath($0.0.url) })
        }
        typeCache[cacheKey] = result
        return result
    }

    static func members(of name: String, in tree: SourceFileSyntax, qualifier: [String]) -> [MemberBlockSyntax]? {
        let finder = TypeFinder(name: name)
        finder.walk(tree)
        let found = finder.found.filter { $0.enclosing == qualifier }.map(\.members)
        return found.isEmpty ? nil : found
    }

    /// The `var name ... = value` binding of a property in a member block.
    static func binding(named name: String, in members: MemberBlockSyntax) -> PatternBindingSyntax? {
        for member in members.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class) })
            else { continue }
            for binding in variable.bindings {
                let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                if identifier?.trimmingCharacters(in: CharacterSet(charactersIn: "`")) == name { return binding }
            }
        }
        return nil
    }

    // MARK: Writing values

    func writeDefault(_ new: DialKitJSONValue, old: DialKitJSONValue, property: String, ofType typeName: String,
                      preferring preferred: ParsedFile?, key: String, path: String,
                      qualifier: [String]?, context: FunctionCallExprSyntax?) -> [SourceSaveResult] {
        switch lookup(type: typeName, preferring: preferred, qualifier: qualifier, context: context) {
        case .missing:
            return [SourceSaveResult(key: key, path: path, saved: false,
                               reason: "couldn't find `\(typeName)` in your code")]
        case let .ambiguous(files):
            return [SourceSaveResult(key: key, path: path, saved: false,
                               reason: "found more than one `\(typeName)` (\(files.joined(separator: ", ")))")]
        case let .found(file, members):
            guard let binding = Self.binding(named: property, in: members) else {
                return [SourceSaveResult(key: key, path: path, saved: false,
                                   reason: "couldn't find `\(property)` in `\(typeName)`")]
            }
            guard let value = binding.initializer?.value else {
                return [SourceSaveResult(key: key, path: path, saved: false,
                                   reason: "`\(typeName).\(property)` has no default value to update")]
            }
            let typeHint = binding.typeAnnotation?.type.trimmedDescription
            return write(new, old: old, into: value, in: file, typeHint: typeHint, key: key, path: path)
        }
    }

    func write(_ new: DialKitJSONValue, old: DialKitJSONValue, into expression: ExprSyntax, in file: ParsedFile,
               typeHint: String?, key: String, path: String, optionalTransition: Bool = false) -> [SourceSaveResult] {
        func skip(_ reason: String) -> [SourceSaveResult] {
            [SourceSaveResult(key: key, path: path, saved: false, reason: reason)]
        }
        func conflict() -> [SourceSaveResult] {
            skip("the value in source differs from the running app. Rebuild before saving")
        }
        func replace(with text: String) -> [SourceSaveResult] {
            var start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
            if expression.trimmedDescription != text {
                var replacement = text
                // In a compact declaration like "var x=1", "=-" would lex as
                // one operator. Swift requires matching whitespace around "=".
                if text.hasPrefix("-"), let token = expression.previousToken(viewMode: .sourceAccurate),
                   token.tokenKind == .equal, token.endPositionBeforeTrailingTrivia.utf8Offset == start {
                    start = token.positionAfterSkippingLeadingTrivia.utf8Offset
                    replacement = " = " + text
                }
                replacements[file.url, default: []].append(Replacement(start: start, end: end, text: replacement))
            }
            var result = SourceSaveResult(key: key, path: path, saved: true)
            result.file = file.url
            return [result]
        }

        // The commit guard covers changes during this save. Also check the
        // literal against the app's baseline for changes made since launch.
        func writeLiteral(_ current: DialKitJSONValue?, as text: String) -> [SourceSaveResult] {
            if current == new { return replace(with: expression.trimmedDescription) }
            guard current == old else { return conflict() }
            return replace(with: text)
        }

        switch new {
        case .number, .integer, .unsignedInteger:
            guard let literal = NumberLiteral(expression) else {
                return skip("its value in code isn't a number literal")
            }
            guard let text = literal.replacement(for: new) else {
                return skip("the value can't be written as a Swift number")
            }
            return writeLiteral(literal.json, as: text)

        case let .bool(value):
            guard expression.is(BooleanLiteralExprSyntax.self) else {
                return skip("its value in code isn't `true` or `false`")
            }
            return writeLiteral(.bool(expression.trimmedDescription == "true"), as: value ? "true" : "false")

        case let .string(value):
            guard !value.lowercased().hasPrefix("data:image/") else { return skip("uploaded images stay local") }
            guard let literal = expression.as(StringLiteralExprSyntax.self),
                  literal.openingQuote.tokenKind == .stringQuote,
                  literal.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }) else {
                return skip("its value in code isn't a plain string literal")
            }
            return writeLiteral(literal.representedLiteralValue.map(DialKitJSONValue.string), as: SwiftLiteral.string(value))

        case .object:
            let text = expression.trimmedDescription
            if let motion = SwiftLiteral.motion(new) {
                if optionalTransition, expression.is(NilLiteralExprSyntax.self) {
                    return writeLiteral(.null, as: motion)
                }
                let explicitType = ["DialSpring", "DialTransition"].first { text.hasPrefix($0) }
                guard text.hasPrefix(".") || explicitType != nil else {
                    return skip("its value in code isn't a DialSpring or DialTransition value DialKit can replace")
                }
                return writeLiteral(motionLiteral(expression, expected: new), as: (explicitType ?? "") + motion)
            }
            guard case let .object(newFields) = new else { return skip("unsupported value") }
            let oldFields: [String: DialKitJSONValue]
            if case let .object(fields) = old { oldFields = fields } else { oldFields = [:] }
            let changed = newFields.keys.sorted().filter { newFields[$0] != oldFields[$0] }
            if changed.isEmpty { return [] }

            guard let call = expression.as(FunctionCallExprSyntax.self), SourceSaver.isInitializer(call) else {
                return skip("its value in code is computed, so DialKit can't edit it")
            }
            let called = call.calledExpression.trimmedDescription
            let typeName: String?
            if called.hasPrefix(".") || called == "Self" {
                typeName = typeHint
            } else {
                typeName = called.hasSuffix(".init") ? String(called.dropLast(5)) : called
            }
            let childType = typeName.flatMap(SourceSaver.typePath)
            var results: [SourceSaveResult] = []
            for field in changed {
                let fieldPath = path + "." + field
                let fieldNew = newFields[field] ?? .null
                let fieldOld = oldFields[field] ?? .null
                if let argument = call.arguments.first(where: { $0.label?.text == field }) {
                    results += write(fieldNew, old: fieldOld, into: argument.expression, in: file,
                                     typeHint: nil, key: key, path: fieldPath).map { $0.under([field]) }
                } else if let childType {
                    results += writeDefault(fieldNew, old: fieldOld, property: field, ofType: childType.name,
                                            preferring: file, key: key, path: fieldPath,
                                            qualifier: childType.qualifier, context: call).map { $0.under([field]) }
                } else {
                    results.append(SourceSaveResult(key: key, path: fieldPath, saved: false,
                                              reason: "couldn't tell which type its value creates"))
                }
            }
            return results

        case let .array(values):
            guard case let .array(previous) = old, previous.count == values.count, (2...4).contains(values.count) else {
                return skip("expected a numeric pair or vector")
            }
            let elements: [ExprSyntax]
            if let array = expression.as(ArrayExprSyntax.self) {
                elements = array.elements.map(\.expression)
            } else if let point = expression.as(FunctionCallExprSyntax.self),
                      ["CGPoint", "CGPoint.init", ".init"].contains(point.calledExpression.trimmedDescription),
                      point.arguments.compactMap({ $0.label?.text }) == ["x", "y"] {
                elements = point.arguments.map(\.expression)
            } else { return skip("expected an array literal or CGPoint") }
            let numbers = elements.compactMap(NumberLiteral.init)
            guard elements.count == values.count, numbers.count == values.count else {
                return skip("coordinates must be number literals")
            }
            // A vector is reported as one property. Validate every coordinate
            // before scheduling any replacements.
            for i in numbers.indices {
                let current = numbers[i].json
                guard current == previous[i] || current == values[i] else { return conflict() }
                guard numbers[i].replacement(for: values[i]) != nil else {
                    return skip("a coordinate can't be written as a Swift number")
                }
            }
            for i in elements.indices where previous[i] != values[i] {
                _ = write(values[i], old: previous[i], into: elements[i], in: file, typeHint: nil, key: key, path: path)
            }
            var result = SourceSaveResult(key: key, path: path, saved: true)
            result.file = file.url
            return [result]
        case .null:
            if optionalTransition {
                if expression.is(NilLiteralExprSyntax.self) { return replace(with: "nil") }
                return writeLiteral(motionLiteral(expression, expected: old), as: "nil")
            }
            return skip("DialKit can't write this kind of value yet")
        }
    }

    // Stay within the literal clips dictionary. Never follow a computed timeline
    // into another declaration or rewrite the containing expression.
    func writeTimeline(_ new: DialKitJSONValue, old: DialKitJSONValue, into expression: ExprSyntax, in file: ParsedFile,
                       key: String, path: String, root: Bool = false) -> [SourceSaveResult] {
        func skip(_ path: String) -> [SourceSaveResult] {
            [SourceSaveResult(key: key, path: path, saved: false, reason: "expected an explicit timeline literal")]
        }
        func child(_ name: String) -> ExprSyntax? {
            if let dictionary = expression.as(DictionaryExprSyntax.self),
               case let .elements(entries) = dictionary.content {
                return entries.first { $0.key.trimmedDescription == SwiftLiteral.string(name) }?.value
            }
            guard !root, let call = expression.as(FunctionCallExprSyntax.self),
                  ["DialClip", "DialStep", "DialTrack", ".init"].contains(call.calledExpression.trimmedDescription) else { return nil }
            return call.arguments.first { $0.label?.text == name }?.expression
        }
        if root {
            guard let target = child(key) else { return skip(path) }
            return writeTimeline(new, old: old, into: target, in: file, key: key, path: path)
        }
        if case let .array(values) = new, case let .array(previous) = old,
           let array = expression.as(ArrayExprSyntax.self), values.count == previous.count, values.count == array.elements.count {
            let elements = Array(array.elements)
            return values.indices.filter { values[$0] != previous[$0] }.flatMap { i in
                writeTimeline(values[i], old: previous[i], into: elements[i].expression, in: file, key: key, path: "\(path)[\(i)]")
                    .map { $0.under([String(i)]) }
            }
        }
        if case var .object(fields) = new, SwiftLiteral.motion(new) == nil, case var .object(previous) = old {
            let call = expression.as(FunctionCallExprSyntax.self)
            let constructor = call?.calledExpression.trimmedDescription
            let labels = call?.arguments.compactMap { $0.label?.text } ?? []
            // A scalar track encodes the convenience initializer as a single step.
            let isScalarTrack = (constructor == "DialTrack" || constructor == ".init") && labels.contains("to")
                && labels.contains("from") && !labels.contains("steps") && fields["delay"] != nil
            if isScalarTrack {
                func flatten(_ fields: inout [String: DialKitJSONValue]) -> Bool {
                    guard case let .array(steps)? = fields["steps"], steps.count == 1,
                          case let .object(step) = steps[0], case let .object(to)? = step["to"],
                          let value = to["value"], let duration = step["duration"] else { return false }
                    fields["steps"] = nil
                    fields["to"] = value
                    fields["duration"] = duration
                    fields["transition"] = step["transition"]
                    return true
                }
                guard flatten(&fields), flatten(&previous) else { return skip(path) }
            }
            var results = [SourceSaveResult]()
            var missing = [String: DialKitJSONValue]()
            func components(_ name: String) -> [String] {
                guard isScalarTrack else { return [name] }
                switch name {
                case "to": return ["steps", "0", "to", "value"]
                case "duration", "transition": return ["steps", "0", name]
                default: return [name]
                }
            }
            // Codable omits a nil step transition. Saving an earlier version
            // must clear the override so the step inherits the clip again.
            let isStep = constructor == "DialStep" || (constructor == ".init" && labels.contains("duration")
                && labels.contains("to") && !labels.contains("from") && fields["at"] == nil)
            let isClip = constructor == "DialClip" || (constructor == ".init" && fields["at"] != nil)
            // Removing an explicit argument after launch is also a source edit.
            func implicitValue(_ name: String) -> DialKitJSONValue? {
                switch name {
                case "at", "delay": return .number(0)
                case "loop": return .bool(false)
                case "transition": return isClip ? DialKitJSONValue(encoding: DialClip().transition) : .null
                case "duration" where isClip:
                    let curve = previous["transition"]?.decode(as: DialTransition.self) ?? DialClip().transition
                    return .number(DialClip(transition: curve).duration)
                default: return nil
                }
            }
            for name in Set(fields.keys).union(previous.keys).sorted() where fields[name] != previous[name] {
                if name == "transition", isStep || isScalarTrack, let target = child(name) {
                    results += write(fields[name] ?? .null, old: previous[name] ?? .null, into: target, in: file,
                                     typeHint: nil, key: key, path: path + "." + name, optionalTransition: true)
                        .map { $0.under(components(name)) }
                    continue
                }
                guard let field = fields[name] else {
                    results += skip(path + "." + name)
                    continue
                }
                if let target = child(name) {
                    results += writeTimeline(field, old: previous[name] ?? .null, into: target, in: file,
                                             key: key, path: path + "." + name)
                        .map { $0.under(components(name)) }
                } else if let implicit = implicitValue(name), implicit != (previous[name] ?? .null) {
                    results.append(SourceSaveResult(key: key, path: path + "." + name, saved: false,
                                                    reason: "the argument was removed in source. Rebuild before saving"))
                } else { missing[name] = field }
            }
            if !missing.isEmpty, let call, let constructor,
               ["DialClip", "DialStep", "DialTrack", ".init"].contains(constructor) {
                let order: [String]
                if isClip {
                    order = ["at", "duration", "from", "to", "transition", "loop", "steps", "props"]
                } else if constructor == "DialTrack" || (constructor == ".init" && fields["delay"] != nil) {
                    order = ["delay", "from", "to", "duration", "transition", "steps"]
                } else {
                    order = ["duration", "to", "transition"]
                }
                if let paren = call.rightParen, labels.count == call.arguments.count,
                   labels.allSatisfy(order.contains), !call.hasError {
                    // Insert only known optional labels, in Swift parameter order.
                    // Group adjacent insertions so their order never depends on sort stability.
                    var additions = [Int: [String]]()
                    for (index, name) in order.enumerated() {
                        guard let field = missing[name] else { continue }
                        let text: String?
                        switch (name, field) {
                        case ("at", .number(let n)), ("delay", .number(let n)), ("duration", .number(let n)):
                            text = SwiftLiteral.number(n, preferInteger: true)
                        case ("loop", .bool(let loop)): text = loop ? "true" : "false"
                        case ("transition", _):
                            let motion = SwiftLiteral.motion(field)
                            text = motion?.hasPrefix(".spring(") == true || motion?.hasPrefix(".easing(") == true ? motion : nil
                        default: text = nil
                        }
                        guard let text else { continue }
                        let following = call.arguments.first { arg in
                            guard let label = arg.label?.text, let position = order.firstIndex(of: label) else { return false }
                            return position > index
                        }
                        let offset = following?.positionAfterSkippingLeadingTrivia.utf8Offset
                            ?? paren.positionAfterSkippingLeadingTrivia.utf8Offset
                        additions[offset, default: []].append(name + ": " + text)
                        missing[name] = nil
                        let subpath = path + "." + name
                        var result = SourceSaveResult(key: key, path: subpath, saved: true)
                        result.file = file.url
                        results.append(result.under(components(name)))
                    }
                    for (offset, args) in additions {
                        let appending = offset == paren.positionAfterSkippingLeadingTrivia.utf8Offset
                        let prefix = appending && !labels.isEmpty && call.arguments.last?.trailingComma == nil ? ", " : ""
                        let text = prefix + args.joined(separator: ", ") + (appending ? "" : ", ")
                        replacements[file.url, default: []].append(Replacement(start: offset, end: offset, text: text))
                    }
                }
            }
            for name in missing.keys.sorted() { results += skip(path + "." + name) }
            return results
        }
        guard !expression.is(DictionaryExprSyntax.self) else { return skip(path) }
        if case .object = new, SwiftLiteral.motion(new) == nil { return skip(path) }
        return write(new, old: old, into: expression, in: file, typeHint: nil, key: key, path: path)
    }

    // MARK: Writing files

    /// Apply every replacement. A file that changed since it was read is left alone.
    func commit() -> (files: [URL], failed: [URL: String]) {
        var written: [URL] = []
        var failed: [URL: String] = [:]
        for (url, edits) in replacements.sorted(by: { $0.key.path < $1.key.path }) where !edits.isEmpty {
            guard let file = cache[url] else { continue }
            let sorted = edits.sorted { $0.start > $1.start }
            var previousStart = Int.max
            var overlapping = false
            for edit in sorted {
                if edit.end > previousStart { overlapping = true }
                previousStart = edit.start
            }
            if overlapping {
                failed[url] = "two values pointed at the same code in \(saver.relativePath(url))"
                continue
            }
            guard let current = saver.read(url), current == file.text else {
                failed[url] = "\(saver.relativePath(url)) changed on disk while saving; try again"
                continue
            }
            var bytes = Array(file.text.utf8)
            for edit in sorted {
                bytes.replaceSubrange(edit.start..<edit.end, with: Array(edit.text.utf8))
            }
            do {
                try saver.replace(url, data: Data(bytes), original: file.text)
                written.append(url)
            } catch {
                failed[url] = "couldn't write \(saver.relativePath(url)): \(error.localizedDescription)"
            }
        }
        return (written, failed)
    }
}

// MARK: - Literals

private struct NumberLiteral {
    let isInteger: Bool
    let value: Double
    let json: DialKitJSONValue

    func replacement(for new: DialKitJSONValue) -> String? {
        switch new {
        case let .number(number): return SwiftLiteral.number(number, preferInteger: isInteger)
        case let .integer(number) where isInteger: return String(number)
        case let .unsignedInteger(number) where isInteger: return String(number)
        default: return nil
        }
    }

    init?(_ expression: ExprSyntax) {
        var inner = expression
        if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-" {
            inner = prefix.expression
        }
        if inner.is(IntegerLiteralExprSyntax.self) {
            isInteger = true
        } else if inner.is(FloatLiteralExprSyntax.self) {
            isInteger = false
        } else {
            return nil
        }
        let text = inner.trimmedDescription.replacingOccurrences(of: "_", with: "")
        let negative = expression.is(PrefixOperatorExprSyntax.self)
        if isInteger {
            let radix: Int
            switch text.prefix(2) {
            case "0x": radix = 16
            case "0b": radix = 2
            case "0o": radix = 8
            default: radix = 10
            }
            let digits = text.dropFirst(radix == 10 ? 0 : 2)
            guard let magnitude = UInt64(digits, radix: radix) else { return nil }
            value = negative ? -Double(magnitude) : Double(magnitude)
            if magnitude < 1 << 53 {
                json = .number(value)
            } else if negative {
                guard let signed = Int64("-" + digits, radix: radix) else { return nil }
                json = .integer(signed)
            } else if let signed = Int64(exactly: magnitude) {
                json = .integer(signed)
            } else {
                json = .unsignedInteger(magnitude)
            }
        } else {
            guard let magnitude = Double(text), magnitude.isFinite else { return nil }
            value = negative ? -magnitude : magnitude
            json = .number(value)
        }
    }
}

// Read only the literal constructors we can write. A computed argument, even
// inside a familiar constructor, must survive a save untouched.
private func motionLiteral(_ expression: ExprSyntax, expected: DialKitJSONValue) -> DialKitJSONValue? {
    func arguments(_ expr: ExprSyntax, _ names: [String], _ labels: [String]) -> [ExprSyntax]? {
        guard let call = expr.as(FunctionCallExprSyntax.self), !call.hasError,
              names.contains(call.calledExpression.trimmedDescription),
              call.arguments.map({ $0.label?.text ?? "" }) == labels else { return nil }
        return call.arguments.map(\.expression)
    }
    func spring(_ expr: ExprSyntax) -> DialSpring? {
        if [".default", "DialSpring.default"].contains(expr.trimmedDescription) { return .default }
        if let args = arguments(expr, [".time", "DialSpring.time"], ["duration", "bounce"]),
           let duration = NumberLiteral(args[0]), let bounce = NumberLiteral(args[1]) {
            return .time(duration: duration.value, bounce: bounce.value)
        }
        if let args = arguments(expr, [".physics", "DialSpring.physics"], ["stiffness", "damping", "mass"]),
           let k = NumberLiteral(args[0]), let d = NumberLiteral(args[1]), let m = NumberLiteral(args[2]) {
            return .physics(stiffness: k.value, damping: d.value, mass: m.value)
        }
        return nil
    }
    func bezier(_ expr: ExprSyntax) -> DialBezier? {
        if [".standard", "DialBezier.standard"].contains(expr.trimmedDescription) { return .standard }
        guard let args = arguments(expr, [".init", "DialBezier", "DialBezier.init"], ["x1", "y1", "x2", "y2"]),
              let x1 = NumberLiteral(args[0]), let y1 = NumberLiteral(args[1]),
              let x2 = NumberLiteral(args[2]), let y2 = NumberLiteral(args[3]) else { return nil }
        return DialBezier(x1: x1.value, y1: y1.value, x2: x2.value, y2: y2.value)
    }
    if expected.decode(as: DialSpring.self) != nil {
        guard let value = spring(expression) else { return nil }
        return DialKitJSONValue(encoding: value)
    }
    if [".default", "DialTransition.default"].contains(expression.trimmedDescription) {
        return DialKitJSONValue(encoding: DialTransition.default)
    }
    if let args = arguments(expression, [".spring", "DialTransition.spring"], [""]), let value = spring(args[0]) {
        return DialKitJSONValue(encoding: DialTransition.spring(value))
    }
    if let args = arguments(expression, [".easing", "DialTransition.easing"], ["duration", "bezier"]),
       let duration = NumberLiteral(args[0]), let curve = bezier(args[1]) {
        return DialKitJSONValue(encoding: DialTransition.easing(duration: duration.value, bezier: curve))
    }
    return nil
}

public enum SwiftLiteral {
    /// The shortest Swift literal that reads back as `value`.
    public static func number(_ value: Double, preferInteger: Bool) -> String? {
        guard value.isFinite else { return nil }
        if preferInteger, value.rounded() == value {
            // A floating-point literal cannot initialize an Int. Decline an
            // out-of-range conversion, including Double(Int64.max) rounded up.
            guard let integer = Int64(exactly: value) else { return nil }
            return String(integer)
        }
        let text = "\(value)"
        if text.contains("e") || text.contains(".") { return text }
        return text + ".0"
    }

    public static func string(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\0": out += "\\0"
            default:
                // Control and invisible formatting characters (including bidi overrides and
                // zero-width spaces) are written as escapes so they can't hide in the source.
                if scalar.value < 0x20 || scalar.value == 0x7F || scalar.properties.generalCategory == .format
                    || scalar.properties.generalCategory == .control
                    || scalar.properties.generalCategory == .lineSeparator
                    || scalar.properties.generalCategory == .paragraphSeparator {
                    out += "\\u{\(String(scalar.value, radix: 16))}"
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    /// A DialSpring or DialTransition, from its Codable JSON, as `.time(...)`, `.spring(...)` and so on.
    public static func motion(_ value: DialKitJSONValue) -> String? {
        guard case let .object(fields) = value, fields.count == 1, let (name, payload) = fields.first,
              case let .object(arguments) = payload else { return nil }
        func num(_ key: String) -> String? {
            guard case let .number(value)? = arguments[key] else { return nil }
            return number(value, preferInteger: true)
        }
        switch name {
        case "time":
            guard arguments.count == 2, let duration = num("duration"), let bounce = num("bounce") else { return nil }
            return ".time(duration: \(duration), bounce: \(bounce))"
        case "physics":
            guard arguments.count == 3, let stiffness = num("stiffness"), let damping = num("damping"),
                  let mass = num("mass") else { return nil }
            return ".physics(stiffness: \(stiffness), damping: \(damping), mass: \(mass))"
        case "easing":
            guard arguments.count == 2, let duration = num("duration"),
                  case let .object(bezier)? = arguments["bezier"], bezier.count == 4 else { return nil }
            let parts = ["x1", "y1", "x2", "y2"].compactMap { key -> String? in
                guard case let .number(value)? = bezier[key] else { return nil }
                return number(value, preferInteger: true).map { "\(key): \($0)" }
            }
            guard parts.count == 4 else { return nil }
            return ".easing(duration: \(duration), bezier: DialBezier(\(parts.joined(separator: ", "))))"
        case "spring":
            guard arguments.count == 1, let inner = arguments["_0"], let spring = motion(inner),
                  spring.hasPrefix(".time") || spring.hasPrefix(".physics") else { return nil }
            return ".spring(\(spring))"
        default:
            return nil
        }
    }
}

// MARK: - Visitors

private final class CallFinder: SyntaxVisitor {
    var calls: [FunctionCallExprSyntax] = []

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let called = node.calledExpression.trimmedDescription
        let base = called.split(separator: "<").first.map(String.init) ?? called
        let labels = Set(node.arguments.compactMap { $0.label?.text })
        if base == "DialTimelineState" || base.hasSuffix(".DialTimelineState")
            || base == "DialPanelState" || base.hasSuffix(".DialPanelState")
            || (labels.contains("initial") && labels.contains("controls")) {
            calls.append(node)
        }
        return .visitChildren
    }
}

private final class TypeFinder: SyntaxVisitor {
    let name: String
    var found: [(members: MemberBlockSyntax, enclosing: [String])] = []
    private var stack: [String] = []

    init(name: String) {
        self.name = name
        super.init(viewMode: .sourceAccurate)
    }

    private func enter(_ typeName: String, _ members: MemberBlockSyntax?) {
        if typeName == name, let members { found.append((members, stack)) }
        stack.append(typeName)
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        enter(node.name.text, node.memberBlock)
        return .visitChildren
    }
    override func visitPost(_ node: StructDeclSyntax) { stack.removeLast() }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        enter(node.name.text, node.memberBlock)
        return .visitChildren
    }
    override func visitPost(_ node: ClassDeclSyntax) { stack.removeLast() }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        enter(node.name.text, nil)
        return .visitChildren
    }
    override func visitPost(_ node: EnumDeclSyntax) { stack.removeLast() }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        // `extension Settings { struct Config {} }` nests Config in Settings.
        let extended = node.extendedType.trimmedDescription.split(separator: ".").map(String.init)
        stack.append(contentsOf: extended)
        return .visitChildren
    }
    override func visitPost(_ node: ExtensionDeclSyntax) {
        let count = node.extendedType.trimmedDescription.split(separator: ".").count
        stack.removeLast(count)
    }
}
