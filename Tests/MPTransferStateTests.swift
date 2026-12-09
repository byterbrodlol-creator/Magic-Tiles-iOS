import Foundation
@main struct MPTransferStateTests {
    static func main(){
        var checks=0
        func check(_ condition:@autoclosure ()->Bool){checks+=1;guard condition() else{fatalError("Transfer lifecycle regression")}}
        var state=MPTransferState();let original=state.attempt
        state.begin();check(state.attempt != original && !state.relay)
        check(state.startDial());check(!state.startDial());state.resetDial();check(state.startDial())
        let direct=state.attempt;state.useRelay();check(state.relay && state.attempt != direct && !state.startDial())
        let a=state.nextRequest();check(state.accepts(a));let b=state.nextRequest();check(!state.accepts(a)&&state.accepts(b))
        let old=state.attempt;state.stop();check(state.attempt != old && !state.accepts(b) && !state.relay)
        for _ in 0..<4{state.begin();check(state.startDial());state.useRelay();let id=state.nextRequest();check(state.accepts(id));state.stop();check(!state.accepts(id))}
        print("MPTransferState: \(checks) assertions passed")
    }
}
