import Foundation

public enum DialKitCopyInstruction {
    public static func make(panelName: String, valuesJSON: String, timeline: Bool = false) -> String {
        let target = timeline ? "clips passed to DialTimelineState" : "Swift model or initial value passed to DialPanelState"
        return """
        Update the DialKit configuration for "\(panelName)" with these values:

        ```json
        \(valuesJSON)
        ```

        Apply these values as the new defaults in the \(target). Keep the existing controls and bindings.
        """
    }
}
