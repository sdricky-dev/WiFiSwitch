import SwiftUI

/// Macro-free bridge to SwiftUI's built-in `State` storage.
///
/// The Command Line Tools toolchain used to build this app doesn't ship the
/// `SwiftUIMacros` plugin, so the `@State` macro cannot be expanded. This small
/// `DynamicProperty` composes the real `SwiftUI.State` type instead and gives
/// views the same local, persistent storage without needing the macro plugin.
@propertyWrapper
struct ViewState<Value>: DynamicProperty {
    private var storage: SwiftUI.State<Value>

    init(wrappedValue: Value) {
        storage = SwiftUI.State(wrappedValue: wrappedValue)
    }

    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }

    var projectedValue: Binding<Value> {
        storage.projectedValue
    }
}
