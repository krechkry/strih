import SwiftUI
@testable import Bombocut

@MainActor @Observable final class WordsJob { func begin(_ s: Session) {}; func cancel() {} }
struct CaptionsPanel: View { let s: Session; var body: some View { Spacer() } }
struct MusicPanel: View { let s: Session; var body: some View { Spacer() } }
struct EffectsPanel: View { let s: Session; var body: some View { Spacer() } }
struct Inspector: View { let s: Session; var body: some View { Color.clear } }
struct StylesHome: View { var body: some View { Color.clear } }
struct TalkView: View { let s: Session; var body: some View { Color.clear } }
@MainActor @Observable final class ExportJob { var running = false }
struct ExportCard: View { let s: Session, e: ExportJob; var body: some View { Color.clear } }
struct ClaudeButton: View { let s: Session; var body: some View { EmptyView() } }
enum SettingsWindow { @MainActor static func show() {} }
extension Session { func openExport() {} }
