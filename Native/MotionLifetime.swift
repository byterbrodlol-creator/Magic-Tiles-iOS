import Foundation
#if canImport(Combine)
import Combine
#endif

/// One cancellable sequence per animation key. All scheduling and completion
/// is serialized on the main actor; an old sequence cannot clear a new one.
/// Not a source of presentation state: each view still owns its animation values.
final class MotionLifetime {
    private struct Entry {let id:UUID;let task:Task<Void,Never>}
    private var entries:[String:Entry]=[:]
    @MainActor func run(_ key:String="motion",operation:@escaping @MainActor () async -> Void){
        cancel(key)
        let id=UUID()
        let task=Task{@MainActor [weak self] in
            guard !Task.isCancelled else{return}
            await operation()
            guard let self,self.entries[key]?.id==id else{return}
            self.entries.removeValue(forKey:key)
        }
        entries[key]=Entry(id:id,task:task)
    }
    @MainActor func after(_ seconds:Double,key:String="motion",action:@escaping @MainActor ()->Void){
        run(key){
            guard await Self.wait(seconds) else{return}
            action()
        }
    }
    @MainActor func cancel(_ key:String="motion"){entries.removeValue(forKey:key)?.task.cancel()}
    @MainActor func cancelAll(){let tasks=entries.values.map(\.task);entries.removeAll();tasks.forEach{$0.cancel()}}
    @MainActor static func wait(_ seconds:Double) async -> Bool {
        do {try await Task.sleep(nanoseconds:UInt64(max(0,seconds)*1_000_000_000))}
        catch{return false}
        return !Task.isCancelled
    }
    deinit{entries.values.forEach{$0.task.cancel()}}
}
#if canImport(Combine)
extension MotionLifetime:ObservableObject {}
#endif
