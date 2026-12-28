/// A fresh file may install automatically. A batch must keep its confirmed targets
/// across empty scans, and a picker must preserve even an intentionally empty selection.
package struct DeviceSelection {
    package enum Decision: Equatable { case wait, choose, install }
    private enum Mode { case initial, choosing, batch }

    private var mode = Mode.initial
    package var selected: Set<String> = []
    package private(set) var revision = 0

    package init() {}

    /// Ignore any earlier scan or delayed queue transition after a newer action.
    @discardableResult
    package mutating func invalidatePendingWork() -> Int {
        revision += 1
        return revision
    }

    package mutating func confirmTargets() {
        invalidatePendingWork()
        mode = .batch
    }

    package mutating func requireConfirmation() {
        invalidatePendingWork()
        mode = .choosing
    }

    package mutating func decide(ready: Set<String>, autoInstall: Bool) -> Decision {
        guard !ready.isEmpty else { return .wait }
        switch mode {
        case .initial:
            selected = ready
            if autoInstall && ready.count == 1 { return .install }
        case .batch:
            if autoInstall && !selected.isEmpty && selected.isSubset(of: ready) { return .install }
            selected.formIntersection(ready)
        case .choosing:
            selected.formIntersection(ready)
        }
        mode = .choosing
        return .choose
    }
}
