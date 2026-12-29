import DialkitmacOS
import DialkitmacOSProtocol
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

struct DialImageRow: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panelID: UUID
    let path: String
    let imageID: String?
    private var uploads: [DialKitInspectorService.ImageUpload] { service.imageOptions(panelID: panelID, path: path) }
    private var upload: DialKitInspectorService.ImageUpload? { uploads.first { $0.id == imageID } }
    let title: String
    let options: [DialOption]
    @Binding var value: String
    @State private var importing = false
    @State private var failed = false
    @State private var preview: Image?

    private var selectionLabel: String {
        if value == "data:image/" { return upload?.name ?? "Uploaded image" }
        return options.first { $0.value == value }?.label ?? (value.isEmpty ? "Choose image" : "Image")
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if let preview {
                preview.resizable().scaledToFill().frame(width: DialMetrics.fieldHeight, height: DialMetrics.fieldHeight).clipShape(.rect(cornerRadius: 5))
            }
            Menu {
                ForEach(options) { option in Button(option.label) { value = option.value } }
                ForEach(uploads) { item in Button(item.name) { value = item.url } }
                Button("Choose image…") { importing = true }
                if !value.isEmpty { Button("Remove", role: .destructive) { value = "" } }
            } label: {
                Text(selectionLabel)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 146, alignment: .trailing)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .dialRow(trailing: DialMetrics.fieldInset)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            if case let .success(url) = result { load(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            load(url)
            return true
        }
        .alert("Choose a valid image up to 10 MB", isPresented: $failed) { Button("OK") {} }
        .task(id: value == "data:image/" ? imageID : value) {
            let value = value == "data:image/" ? upload?.url ?? "" : value
            preview = nil
            if value.hasPrefix("data:image/"), let comma = value.firstIndex(of: ","),
                let data = Data(base64Encoded: String(value[value.index(after: comma)...])),
                let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 128,
                    ] as CFDictionary)
            {
                preview = Image(decorative: image, scale: 1)
            }
        }
    }

    private func load(_ url: URL) {
        Task {
            let image = await Task.detached(priority: .userInitiated) { () -> DialKitInspectorService.ImageUpload? in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let limit = 10 * 1024 * 1024
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit,
                    let data = try? Data(contentsOf: url), data.count <= limit,
                    let source = CGImageSourceCreateWithData(data as CFData, nil),
                    CGImageSourceGetCount(source) > 0, let type = CGImageSourceGetType(source),
                    let mime = UTType(type as String)?.preferredMIMEType, mime.hasPrefix("image/")
                else { return nil }
                let dataURL = "data:\(mime);base64," + data.base64EncodedString()
                return .init(id: DialKitControlSnapshot.uploadID(dataURL), name: url.lastPathComponent, url: dataURL)
            }.value
            guard let image else { failed = true; return }
            service.rememberImage(panelID: panelID, path: path, image: image)
            value = image.url
        }
    }
}

struct DialPathRow: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panelID: UUID
    let path: String
    private var tool: DialPathTool? {
        service.snapshot?.panels.first { $0.id == panelID }?.pathCanvases?[path]
    }
    let title: String
    let size: CGSize
    @Binding var value: String
    @State private var drawing = false
    @State private var linked = true
    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                if let tool {
                    ForEach([DialPathTool.edit, .draw], id: \.self) { choice in
                        Button {
                            service.command(.pathTool(path: path, tool: tool == choice ? .off : choice), panelID: panelID)
                        } label: {
                            Text(choice == .edit ? "Edit" : "Draw").frame(width: 60)
                        }
                        .buttonStyle(VersionActionStyle(selected: tool == choice, compact: true, height: DialMetrics.fieldHeight))
                        .help("Toggle the path editor on the artwork")
                    }
                } else {
                    Button {
                        linked.toggle()
                    } label: {
                        Image(systemName: "link").opacity(linked ? 1 : 0.35).frame(width: 32, height: 34)
                    }.accessibilityLabel("Link tangents")
                    Picker("Tool", selection: $drawing) {
                        Text("Edit").tag(false)
                        Text("Draw").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 126)
                }
            }
            if tool == nil {
                DialPathCanvas(value: $value, size: size, drawing: $drawing, linked: linked)
                .frame(height: min(260, max(100, 300 * size.height / size.width)))
                .padding(.bottom, 10)
            }
        }.padding(.vertical, tool == nil ? 4 : 0).dialRow(trailing: DialMetrics.fieldInset)
    }
}
