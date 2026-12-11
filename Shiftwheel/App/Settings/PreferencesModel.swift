import Observation
import SwiftUI

/// Observable face of `PreferencesStore` for the settings panes. Every change goes through the store, which clamps
/// it and writes it to disk; the wheel and the job queue read the same store, so a change applies to the next drag.
@MainActor
@Observable
final class PreferencesModel {
    static let shared = PreferencesModel(store: .shared)

    @ObservationIgnored private let store: PreferencesStore
    private(set) var value: Preferences

    init(store: PreferencesStore) {
        self.store = store
        value = store.current
    }

    func update(_ change: (inout Preferences) -> Void) {
        value = store.update(change)
    }

    func resetAll() {
        store.resetAll()
        value = store.current
    }

    /// A binding to one field of the preferences.
    func binding<T>(_ keyPath: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(
            get: { self.value[keyPath: keyPath] },
            set: { newValue in self.update { $0[keyPath: keyPath] = newValue } }
        )
    }

    /// A binding to an integer field edited with a slider or stepper (`Double`).
    func doubleBinding(_ keyPath: WritableKeyPath<Preferences, Int>) -> Binding<Double> {
        Binding(
            get: { Double(self.value[keyPath: keyPath]) },
            set: { newValue in self.update { $0[keyPath: keyPath] = Int(newValue.rounded()) } }
        )
    }
}
