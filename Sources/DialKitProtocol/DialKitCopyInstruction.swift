import Foundation

public enum DialKitCopyInstruction {
    public static func make(panelName: String, valuesJSON: String) -> String {
        """
        Update the DialKit configuration for "\(panelName)" with these values:

        ```json
        \(valuesJSON)
        ```

        Apply these values as the new defaults in the Swift model or initial value passed to DialPanelState. Keep the existing controls and bindings.
        """
    }
}
