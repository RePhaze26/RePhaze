import SwiftUI

/// Stand-in for `@State`.
///
/// In the macOS 27 SDK, `@State` is a macro, and its plugin ships only with the full
/// Xcode app. Building with just the Command Line Tools fails with
/// "plugin for module 'SwiftUIMacros' not found". `@StateObject` is still an ordinary
/// property wrapper, so view-local state lives in one of these instead:
///
///     @StateObject private var search = LocalState("")
///     TextField("Search", text: $search.value)
final class LocalState<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}
