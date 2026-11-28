import Darwin
import SwitchStationCore

/// Captures the currently focused host window at SessionStart / UserPromptSubmit (WIN-02).
/// Production implementation: `AXWindowCapture`. `NoWindowCapture` is kept for tests/previews.
@MainActor
protocol WindowCapturing {
    /// `hostPID`: the GUI app that runs the agent (from the hook's process chain), when known.
    /// `existing`: the session's current binding. Returning nil keeps the existing binding.
    /// `projectName`: steers away from a focused sibling window that names another project.
    func captureWindow(hostPID: pid_t?, existing: WindowBinding?, projectName: String?) -> WindowBinding?
    /// For a session with no binding seen on a non-capturing event (Stop): the host app's window
    /// whose title names the project, else its focused window.
    func captureHostWindow(hostPID: pid_t, projectName: String) -> WindowBinding?
}

struct NoWindowCapture: WindowCapturing {
    func captureWindow(hostPID: pid_t?, existing: WindowBinding?, projectName: String?) -> WindowBinding? { nil }
    func captureHostWindow(hostPID: pid_t, projectName: String) -> WindowBinding? { nil }
}
