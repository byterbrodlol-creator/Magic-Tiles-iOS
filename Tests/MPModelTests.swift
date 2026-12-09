import Foundation
@main struct MPModelTests {
    static func main(){
        var checks=0
        func check(_ condition:@autoclosure ()->Bool,_ message:String){
            checks+=1;guard condition() else{fatalError(message)}
        }
        let part=MPPart(sha:String(repeating:"a",count:64),size:1024)
        func song(_ mode:MPMode,_ engine:ChartEngine,_ format:Int,_ roles:[MPRole]?=nil)->MPSong{
            MPSong(id:UUID().uuidString,title:"Test",artist:"",ext:"wav",duration:30,count:roles?.map(\.count).max() ?? 12,difficulty:"Normal",engine:engine.rawValue,mode:mode,format:format,audio:part,map:part,cover:nil,roles:roles)
        }
        for mode in [MPMode.score,.accuracy,.survival]{
            check(song(mode,.adaptive,1).valid(previewEnabled:false),"Adaptive manifest")
            check(song(mode,.classic,1).valid(previewEnabled:false),"Classic compatibility")
            check(song(mode,.phonon,2).valid(previewEnabled:true),"Phonon 2 format")
            check(!song(mode,.phonon,2).valid(previewEnabled:false),"Capability check")
            check(!song(mode,.adaptive,2).valid(previewEnabled:true),"Wrong engine")
            check(!song(mode,.phonon,4).valid(previewEnabled:true),"Ensemble-only format")
        }
        // Twelve rows, with a chord on each third row. All rows must be
        // assigned exactly once and no chord may be split across participants.
        var notes=[Note]()
        for i in 0..<12{
            let chord=i%3==0
            notes.append(Note(id:notes.count,time:Double(i)+1,lane:0,chord:chord))
            if chord{notes.append(Note(id:notes.count,time:Double(i)+1,lane:2,chord:true))}
        }
        let stem=EnsembleRolePlanner.StemChart(stem:"vocals",notes:notes)
        for n in 2...4{
            let players=(0..<n).map{_ in UUID().uuidString}
            guard let assignments=EnsembleRolePlanner.assign([stem],players:players) else{fatalError("Missing assignment")}
            let roles=assignments.map{MPRole(player:$0.player,stems:$0.stems,count:$0.notes!.count,part:$0.part)}
            let value=song(.ensemble,.phonon,4,roles)
            check(value.valid(previewEnabled:true),"Format 4 must accept split charts")
            check(!value.valid(previewEnabled:false),"Preview capability required")
            check(!song(.ensemble,.phonon,3,roles).valid(previewEnabled:true),"Old format does not support split stems")
            check(!song(.ensemble,.adaptive,4,roles).valid(previewEnabled:true),"Wrong engine")
            let charts=assignments.map{MPRoleChart(player:$0.player,notes:$0.notes!)}
            let map=MPChart(version:4,generator:1,phononRevision:3,lyrics:"",bpm:120,notes:charts[0].notes,roleCharts:charts)
            let decoded=try! JSONDecoder().decode(MPChart.self,from:JSONEncoder().encode(map))
            check(decoded.notes(for:"unknown")==nil,"Unknown player cannot receive another role")
            let all=charts.flatMap(\.notes)
            check(all.count==notes.count,"No missing or duplicated notes")
            let expected=Set(notes.map{"\($0.time)|\($0.lane)"}),actual=Set(all.map{"\($0.time)|\($0.lane)"})
            check(actual==expected,"Exact note geometry")
            for player in players{
                let assigned=decoded.notes(for:player)!
                check(assigned.count==value.noteCount(player),"Manifest count matches role")
                check(assigned.enumerated().allSatisfy{$0.offset==$0.element.id},"Stable per-player IDs")
            }
            for i in stride(from:0,to:12,by:3){check(charts.filter{chart in chart.notes.contains{$0.time==Double(i)+1}}.count==1,"Chord rows stay together")}
            let invalid=roles+[roles[0]]
            check(!song(.ensemble,.phonon,4,invalid).valid(previewEnabled:true),"Duplicate player rejected")
            let unique=["vocals","drums","bass","other"].prefix(n).enumerated().map{index,stem in MPRole(player:players[index],stems:[stem],count:12,part:nil)}
            check(song(.ensemble,.phonon,3,unique).valid(previewEnabled:true),"Unsplit legacy Ensemble remains supported")
        }
        print("MPModelTests: \(checks) assertions passed")
    }
}
