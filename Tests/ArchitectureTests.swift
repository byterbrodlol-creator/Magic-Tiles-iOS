import Foundation

@main struct ArchitectureTests {
    static var checks=0
    static func check(_ value: @autoclosure ()->Bool,_ message:String) {
        precondition(value(),message);checks+=1
    }
    static func almost(_ a:Double,_ b:Double)->Bool {abs(a-b)<1e-10}
    @MainActor static func main() async {
        // Same raw, corrected and smoothed audio time at all supported rates.
        for rate in [1.0,1.25,1.4,2.0] {
            for offset in [-400.0,-250,0,120,350,500] {
                var clock=AudioClock();clock.startAt=100;clock.runOffsetMS=offset
                let correction=TimingRules.correction(offset,rate:rate)
                check(almost(clock.correction(rate:rate),correction),"route offset clamp")
                check(almost(clock.preroll(at:99,rate:rate),-rate),"preroll")
                check(clock.position(at:99)==0 && clock.position(at:101.75)==1.75,"late join")
                var old=SmoothSongClock();old.reset(audio:0,host:100);clock.resetSmoothing(audio:0,host:100)
                for (i,sample) in [0.02,0.033,0.1,0.5,0.44,0.62,0.7].enumerated() {
                    let host=100+Double(i+1)*0.0167
                    let expected=min(20,old.advance(audio:sample,host:host,rate:rate)-correction)
                    check(almost(clock.sampled(audio:sample,host:host,rate:rate,duration:20),expected),"identical smoothed clock")
                }
                check(almost(clock.tail(from:19.2,duration:20,host:200.1,end:200,rate:rate),min(20,max(19.2,20-correction+0.1*rate))),"corrected tail")
                clock.pauseAt=102
                check(clock.shiftPreroll(at:105)==3 && clock.startAt==103,"pause during preroll")
                clock.audioEndHost=200;clock.shiftEnd(at:105)
                check(clock.audioEndHost==203,"pause during tail")
                clock.reachedEnd=true;clock.beginLap()
                check(!clock.reachedEnd && clock.audioEndHost==nil,"lap resets end")
            }
        }
        var anchored=AudioClock();anchored.runOffsetMS=150
        anchored.reanchorPreroll(at:100,clock:-0.5,rate:1.25)
        check(almost(anchored.startAt,100-(-0.5+TimingRules.correction(150,rate:1.25))/1.25),"revive preroll anchor")
        anchored.reanchorTail(at:100,clock:19.8,duration:20,rate:1.25)
        check(almost(anchored.audioEndHost!,100-(19.8-20+TimingRules.correction(150,rate:1.25))/1.25),"revive tail anchor")
        var core=GameplayCore()
        core.session=PlayRecord(title:"Fixture",fingerprint:"fixture",mode:"Hard")
        check(core.award(id:1,points:3,rating:nil,timingMS:-12)==3,"perfect tap")
        check(core.award(id:2,points:15,rating:2,timingMS:5)==2,"hold score independent of grade")
        check(core.award(id:3,points:1,rating:nil,timingMS:nil)==1,"cool tap")
        check(core.score==19 && core.combo==3 && core.perfectChain==0,"score/combo/chain")
        check(core.session?.perfect==1 && core.session?.great==1 && core.session?.cool==1,"judgments")
        check(core.session?.timingSum == -7 && core.session?.timingCount==2 && core.session?.maxCombo==3,"timing and maximum combo")
        check(core.removed==Set([1,2,3]) && core.successful==core.removed,"resolution sets")
        check(core.registerMiss(4,shielded:true),"shield skip")
        check(!core.registerMiss(4),"same note counted once")
        check(core.registerMiss(nil) && core.registerMiss(nil),"distinct wrong touches remain separate")
        check(core.session?.misses==3 && core.session?.skipped==1 && core.session?.totalMisses==3,"miss accounting")
        core.beginLap()
        check(core.registerMiss(4),"same ID in another lap counts again")
        core.successful=[];core.removed=[]
        let notes=[Note(id:0,time:0.1,lane:0),Note(id:1,time:0.3,lane:1),Note(id:2,time:4,lane:2)]
        check(core.nextExpired(in:notes,at:0.2,isHeld:{_ in false})==nil,"do not fail early")
        check(core.nextExpired(in:notes,at:2,isHeld:{$0==0})==nil && core.nextMissIndex==0,"hold blocks miss cursor")
        check(core.nextExpired(in:notes,at:2,isHeld:{_ in false})?.id==0,"oldest expired note")
        core.markResolved(0)
        check(core.nextExpired(in:notes,at:2,isHeld:{_ in false})?.id==1 && core.nextMissIndex==1,"skip already resolved")
        check(core.nextExpired(in:notes,at:2,isHeld:{_ in false})?.id==1,"failure leaves cursor pending")
        core.markResolved(1)
        check(core.nextExpired(in:notes,at:2,isHeld:{_ in false})==nil && core.nextMissIndex==2,"stop at future note")
        core.score=30;core.combo=4;core.perfectChain=3
        core.applyContinuePenalty();check(core.score==0 && core.combo==0 && core.perfectChain==0,"continue floors at zero")
        core.score=75;core.applyContinuePenalty();check(core.score==25,"continue costs exactly 50")
        let oldMisses=core.session?.totalMisses
        core.partialHold(id:9,bonus:7);check(core.score==32 && core.combo==0 && core.successful.contains(9),"partial hold bonus retained")
        check(core.session?.totalMisses==oldMisses,"partial hold does not double-count miss before coordinator registers it")
        core.resetScore();check(core.score==0 && core.combo==0 && core.session?.perfect==1,"solo continue retains cumulative judgments")
        let run=SessionProgress.begin(title:"Fixture",fingerprint:"fixture",mode:"Hard",custom:true,accountID:"account",engine:"Phonon",chartKey:"key")
        check(run.custom && run.accountID=="account" && run.engine=="Phonon" && run.chartKey=="key" && run.xpSeconds==0 && run.skippedIncludedInMisses==true,"run record identity and initialization")
        var earlier=run;earlier.score=120;earlier.stars=2;earlier.crowns=1;earlier.perfect=10;earlier.updatedAt=Date(timeIntervalSince1970:41)
        let now=Date(timeIntervalSince1970:42)
        let snapshot=SessionProgress.snapshot(earlier,score:30,lap:0,medalProgress:0.1,now:now)
        check(snapshot.score==120 && snapshot.stars==2 && snapshot.crowns==1 && snapshot.perfect==10 && snapshot.updatedAt==now && snapshot.id==run.id,"snapshot preserves cumulative progress after continue")
        let finished=SessionProgress.snapshot(snapshot,score:130,lap:2,medalProgress:0,now:now)
        check(finished.score==130 && finished.stars==3 && finished.crowns==3,"lap medal caps")
        let base=SessionProgress.entry(best:20,completions:2,modeBests:nil,modeCompletions:nil,lastPlayed:nil,deviceClears:nil)
        check(base.records==["Normal":20] && base.clears==["Normal":2],"legacy fallback")
        var deviceReads=0
        func deviceID()->String{deviceReads+=1;return "device"}
        let failed=SessionProgress.recording(base,key:"key",score:25,completed:false,device:deviceID())
        check(deviceReads==0,"failed run does not initialize device identity")
        check(failed.records["key"]==25 && failed.completions==2 && failed.deviceClears==nil,"failed run records score without clear")
        let cleared=SessionProgress.recording(failed,key:"key",score:10,completed:true,device:deviceID())
        check(deviceReads==1,"completed run reads device identity once")
        check(cleared.records["key"]==25 && cleared.completions==3 && cleared.clears["key"]==1,"completed run increments device clear without lowering record")
        let remote=ProgressBackup(tracks:["fixture":cleared],history:[finished])
        let merged=SessionProgress.merge(ProgressBackup(),entries:[("fixture",base),("fixture",failed)],history:[earlier],remote:remote)
        check(merged.tracks["fixture"]?.completions==3 && merged.tracks["fixture"]?.records["key"]==25 && merged.history.count==1 && merged.history.first?.score==130,"cloud merge retains latest progress and deduplicates runs")
        let full=ProgressBackup(history:(0..<501).map{_ in PlayRecord(title:"Fixture",fingerprint:"fixture",mode:"Hard")})
        let payload=SessionProgress.cloudPayload(full).flatMap{try? JSONDecoder().decode(ProgressBackup.self,from:$0)}
        check(full.history.count==501 && payload?.history.count==500,"cloud upload caps history without mutating local backup")
        let charts=ChartService()
        let a=charts.begin();let b=charts.begin()
        check(!charts.isCurrent(a) && charts.isCurrent(b),"new request supersedes old")
        do {try a.token.check();preconditionFailure("old request not cancelled")}catch{check(error is CancellationError,"old token cancellation")}
        charts.cancel();do{try b.token.check();preconditionFailure("not cancelled")}catch{check(error is CancellationError,"current cancellation")}
        charts.finish();check(charts.current==nil && !charts.isCurrent(b),"finished request invalidated")
        let c=charts.begin();do{try c.token.check();check(true,"fresh token")}catch{preconditionFailure("fresh token cancelled")}
        func prepared(_ id:Int)->ChartService.PreparedSong {
            .init(analysis:MusicAnalysis(events:[],bpm:nil),maps:[:],reports:[],keys:["fixture":String(id)])
        }
        for i in 0..<8{charts.store(prepared(i),for:String(i))}
        charts.store(prepared(99),for:"0") // original insertion-order cache updates on commit
        charts.store(prepared(8),for:"8")
        check(charts.prepared("1")==nil && charts.prepared("0")?.keys["fixture"]=="99","bounded cache eviction and replacement")
        charts.evict("0");check(charts.prepared("0")==nil,"delete invalidates cached map")
        charts.clearCache();check(charts.prepared("8")==nil && charts.prepared("2")==nil,"engine switch clears cache")
        let motion=MotionLifetime();var actions:[String]=[]
        motion.after(0.06,key:"same"){actions.append("stale")}
        motion.after(0.01,key:"same"){actions.append("latest")}
        motion.after(0.02,key:"other"){actions.append("other")}
        try? await Task.sleep(nanoseconds:150_000_000)
        check(Set(actions)==Set(["latest","other"]) && actions.count==2,"latest wins, independent channels")
        motion.after(0.05,key:"leave"){actions.append("late")};motion.cancelAll()
        try? await Task.sleep(nanoseconds:100_000_000)
        check(!actions.contains("late"),"no action after disappearance")
        motion.run("sequence"){
            actions.append("begin")
            guard await MotionLifetime.wait(0.07) else{return}
            actions.append("end")
        }
        while !actions.contains("begin"){await Task.yield()}
        motion.cancel("sequence")
        try? await Task.sleep(nanoseconds:120_000_000)
        check(actions.contains("begin") && !actions.contains("end"),"cancel multi-step sequence")
        print("Architecture: \(checks) assertions passed")
    }
}
