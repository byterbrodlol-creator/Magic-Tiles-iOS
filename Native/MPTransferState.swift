import Foundation

// Main-thread confined value state. Each new transport window has its own ID;
// asynchronous callbacks must still belong to this selection and attempt.
struct MPTransferState {
    private(set) var attempt=UUID()
    private(set) var relay=false
    private(set) var request:String?
    private(set) var dialing=false
    mutating func begin(){attempt=UUID();relay=false;request=nil;dialing=false}
    mutating func useRelay(){attempt=UUID();relay=true;request=nil;dialing=false}
    mutating func stop(){begin()}
    mutating func startDial()->Bool{guard !relay,!dialing else{return false};dialing=true;return true}
    mutating func resetDial(){dialing=false}
    mutating func nextRequest()->String{let id=UUID().uuidString;request=id;return id}
    func accepts(_ value:String)->Bool{relay && request==value}
}
