/// A refresh replaces presentation metadata while retaining loaded state.
@MainActor
protocol GroupModelRetention {

    associatedtype ViewModel
    var viewModel: ViewModel { get set }
}

extension GroupModelRetention {

    func preservingViewModel(from previous: any GroupModelRetention) -> Self {
        guard let previous = previous as? Self else { return self }

        var updated = self
        updated.viewModel = previous.viewModel
        return updated
    }
}
