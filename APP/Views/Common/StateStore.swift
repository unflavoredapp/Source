import Foundation
import SwiftUI

protocol BindableState {
    associatedtype BindStateType = Void
    var bindings: BindStateType { get set }
}

extension BindableState where BindStateType == Void {
    var bindings: Void {
        get {}
        set {}
    }
}

@MainActor
class StateStoreViewModel<State: BindableState, ViewAction>: ObservableObject {
    @Published private(set) var viewState: State

    var state: State {
        get { viewState }
        set { viewState = newValue }
    }

    init(initialViewState: State) {
        viewState = initialViewState
    }

    func process(viewAction: ViewAction) {
    }

    func send(viewAction: ViewAction) {
        process(viewAction: viewAction)
    }
}
