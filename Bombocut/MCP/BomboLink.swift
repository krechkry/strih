import Foundation

/// What Claude's tools reach in the running app: the open editor, the project list, and a few things only the
/// screens can do (open a project, show the export screen). The screens fill these in while they're shown.
@MainActor
enum BomboLink {
    /// The editor on screen (nil on the home screen).
    static weak var editor: EditorModel?
    /// The project list.
    static weak var store: ProjectStore?
    /// Opens a project in the editor (set by the home screen).
    static var openProject: ((Project) -> Void)?
    /// Shows the open editor's export screen (set by the editor).
    static var showExport: (() -> Void)?

    /// The open editor, or an error Claude understands.
    static func requireEditor() throws -> EditorModel {
        guard let e = editor else {
            throw ToolError("No project is open in BOMBOCUT. Call list_projects, then open_project.")
        }
        return e
    }
}
