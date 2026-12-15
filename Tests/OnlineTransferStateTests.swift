import Foundation

@main struct OnlineTransferStateTests {
    static func main() {
        var transfer = OnlineTransferState()
        precondition(transfer.phase == .transferring && transfer.progress == nil)
        transfer.report(.nan)
        transfer.report(.infinity)
        precondition(transfer.progress == nil)
        transfer.report(0.42)
        transfer.report(0.17)
        precondition(transfer.progress == 0.42)
        transfer.report(1.1)
        precondition(transfer.progress == 1)
        transfer.succeed()
        precondition(transfer.phase == .transferring)
        transfer.beginImport()
        transfer.cancel()
        precondition(transfer.phase == .importing)
        transfer.succeed()
        transfer.fail()
        precondition(transfer.phase == .completed)

        var interrupted = OnlineTransferState()
        interrupted.report(0.2)
        interrupted.cancel()
        interrupted.beginImport()
        interrupted.report(1)
        interrupted.fail()
        precondition(interrupted.phase == .cancelled && interrupted.progress == nil)
        var retried = OnlineTransferState()
        retried.report(-1)
        precondition(retried.progress == 0)
        retried.fail()
        retried.cancel()
        precondition(retried.phase == .failed)
        print("Online transfer state tests passed")
    }
}
