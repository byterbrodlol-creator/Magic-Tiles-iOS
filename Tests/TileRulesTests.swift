import Foundation
@main struct TileRulesTests {
    // Emit the exact failed condition even in optimized CI builds.
    static func check(_ condition: @autoclosure () -> Bool, _ message: String = "", line: Int = #line) {
        guard condition() else {
            FileHandle.standardError.write(Data("TileRulesTests.swift:\(line): \(message.isEmpty ? "Assertion failed" : message)\n".utf8))
            exit(1)
        }
    }
    static func main() {
        do {
            let events=(0..<400).map{MusicEvent(time:Double($0/3)*0.125,strength:0.7)}
            for i in -8..<150 {
                let start=Double(i)*0.125, end=start+Double(abs(i)%11)*0.125
                let expected=events.filter{$0.time>=start && $0.time<=end}.map(\.time)
                check(MusicalEventRange.closed(events,from:start,through:end).map(\.time)==expected,"Indexed contour range must equal full scan")
            }
            check(MusicalEventRange.closed([],from:0,through:1).isEmpty)
            check(MusicalEventRange.closed(events,from:3,through:2).isEmpty)
            let token=PhononCancellation()
            token.cancel()
            do {
                _=try MusicAnalyzer.analyzeStreaming(sampleCount:22050,sampleRate:22050,nextChunk:{[]},checkCancellation:{try token.check()})
                check(false,"Cancelled analysis must not complete")
            } catch is CancellationError {} catch {check(false,"Unexpected cancellation error")}
            let running=PhononCancellation()
            var chunks=0
            do {
                _=try MusicAnalyzer.analyzeStreaming(sampleCount:22050*4,sampleRate:22050,nextChunk:{
                    chunks+=1
                    running.cancel()
                    return Array(repeating:Float(0.1),count:4096)
                },checkCancellation:{try running.check()})
                check(false,"Analysis must stop after cancellation during streaming")
            } catch is CancellationError {} catch {check(false,"Unexpected streaming error")}
            check(chunks<22,"Cancellation must stop before reading all audio")
        }
        do {
            // Vion keeps generated vs manual vs unknown origin independently
            // from the imported flag. Old mtmap files must still decode.
            var generated=VionProvenance.generated(.phonon)
            check(generated.valid && generated.wasEdited==false && generated.editCount==0)
            generated.recordEdit()
            generated.recordEdit()
            check(generated.wasEdited==true && generated.editCount==2)
            generated.imported=true
            let restored=try! JSONDecoder().decode(VionProvenance.self,from:JSONEncoder().encode(generated))
            check(restored==generated && restored.engine=="Phonon" && restored.imported)
            check(VionProvenance.unknown.wasEdited==nil)
            let legacy=Data(#"{"version":1,"fingerprint":"fixture","mode":"Normal","duration":5,"notes":[]}"#.utf8)
            let oldMap=try! JSONDecoder().decode(EditableMap.self,from:legacy)
            check(oldMap.provenance==nil && oldMap.tempo==nil)
            let points=[VionTempoPoint(time:0,bpm:120),VionTempoPoint(time:4,bpm:90)]
            check(VionTempoGrid.valid(points,duration:10))
            check(!VionTempoGrid.valid(Array(points.reversed()),duration:10))
            check(!VionTempoGrid.valid([.init(time:0,bpm:0)],duration:10))
            check(abs(VionTempoGrid.snap(1.13,division:8,points:points,fallback:120)-1.25)<0.00001)
            check(abs(VionTempoGrid.snap(4.32,division:8,points:points,fallback:120)-(4+1.0/3))<0.00001)
            check(VionTempoGrid.snap(4.32,division:0,points:points,fallback:120)==4.32)
            var vionMap=oldMap
            vionMap.provenance=generated;vionMap.tempo=points
            let vionRoundTrip=try! JSONDecoder().decode(EditableMap.self,from:JSONEncoder().encode(vionMap))
            check(vionRoundTrip.provenance==generated && vionRoundTrip.tempo==points)
            let reference=[Note(id:8,time:0.5,lane:1,hold:0.8,slide:1)]
            var comparable=EditableMap(fingerprint:"fixture",mode:"Normal",duration:5,notes:[
                Note(id:99,time:0.5,lane:1,hold:0.8,bends:[0,1])
            ])
            check(VionChartComparison.matches(comparable,reference:reference,mode:.normal))
            comparable.notes[0].bends=[0,-1]
            check(!VionChartComparison.matches(comparable,reference:reference,mode:.normal))
            check(!VionChartComparison.matches(comparable,reference:[],mode:.normal))
        }
        do {
            let colors=BeatReactiveColorTimeline(times:[2,1.2,1,3,Double.nan])
            check(colors.cues == [1,3],"Color cue spacing and sorting")
            check(colors.frame(at:0.9) == .initial)
            check(colors.frame(at:1).progress==0)
            check(abs(colors.frame(at:1.4375).progress-0.5)<0.000001)
            check(colors.frame(at:1.875).progress==1)
            check(colors.frame(at:3).previous==1 && colors.frame(at:3).current==2)
            check(colors.frame(at:100).current==2)
            let quiet=ColorLoudnessEnvelope(levels:Array(repeating:0.009,count:100))
            check(quiet.accents().isEmpty && quiet.accents(vocal:true).isEmpty,"Quiet audio must not be normalized into loud accents")
            let quietVoice=ColorLoudnessEnvelope(levels:(0..<100).map{$0%20<10 ? 0.008:0.022})
            check(quietVoice.accents(vocal:true).isEmpty,"Quiet fluctuating vocals must not trigger")
            let loud=ColorLoudnessEnvelope(levels:Array(repeating:0.012,count:20)+Array(repeating:0.15,count:30)+Array(repeating:0.012,count:20)+Array(repeating:0.16,count:30))
            check(loud.accents().count==2,"Adaptive must find both loud passages")
            check(loud.accents(vocal:true).count==2,"Loud vocal phrases should trigger once each")
            let sustained=ColorLoudnessEnvelope(levels:Array(repeating:0.1,count:100))
            check(sustained.accents(vocal:true).count<=1,"Sustained vocals must not repeatedly trigger")
            let beat=PhononEvent(time:1_100_000,duration:0,intensity:0.95,confidence:0.8,importance:0.9,beatPhase:0,kind:1,pitch:-1,band:0,section:0,motif:0,sources:1,voices:0)
            let map=PhononEventMap(duration:5_000_000,events:[beat],mode:"Fixture",seed:1)
            let analysis=MusicAnalysis(events:[],bpm:120,phonon:map,vocalColorAccents:[3.5])
            check(BeatReactiveColorTimeline(analysis:analysis,envelope:loud,phonon:true).cues==[1.1,3.5],"Phonon must react to strong beats without pitch and separated loud vocals")
            check(quiet.strongBeatTimes(map).isEmpty,"A normalized strong beat in quiet PCM must not trigger")
            check(abs(ColorSensitivity.minimumGap(0)-8)<0.000001 && abs(ColorSensitivity.minimumGap(1)-1.35)<0.000001)
            let repeated=(0..<30).map{Double($0)*1.5}
            let frequent=BeatReactiveColorTimeline(times:repeated,sensitivity:1)
            let rare=BeatReactiveColorTimeline(times:repeated,sensitivity:0)
            check(frequent.cues.count==30 && rare.cues.count<10,"Lower sensitivity must reduce transition frequency")
            check(zip(rare.cues.dropFirst(),rare.cues).allSatisfy{$0.0-$0.1>=8})
            check(quietVoice.accents(vocal:true,sensitivity:0).isEmpty)
            check(loud.strongBeatTimes(map,sensitivity:1).count==1)
            check(loud.strongBeatTimes(map,sensitivity:0).isEmpty,"Lower sensitivity must reject less powerful Phonon beats")
            let scores=BeatReactiveColorScores(analysis:analysis,envelope:loud,phonon:true)
            check(scores.timelines.count==11)
            check(scores.frame(at:1.1,sensitivity:1)==BeatReactiveColorTimeline(analysis:analysis,envelope:loud,phonon:true).frame(at:1.1))
            check(BeatReactiveColorTimeline.scale(0)==0 && BeatReactiveColorTimeline.scale(1)==1)
            check(abs(BeatReactiveColorTimeline.scale(0.612745)-1.05265)<0.000001)
            check(abs(BeatReactiveColorTimeline.scale(0.81)-0.9571)<0.000001)
            check(abs(BeatReactiveColorTimeline.squareScale(progress:0.3125,x:0,y:0,maxDistance:20)-1.05265)<0.000001)
        }
        // Dense syncopated synthetic onset map: difficult modes must add actual
        // attacks, not simply increase the rate of the same notes.
        let raw = (0..<450).map { i -> MusicEvent in
            let time = Double(i)*0.20+(i%3==0 ? 0.004:0)
            let accent = i%4==0 ? 0.95 : i%2==0 ? 0.54 : 0.20
            return MusicEvent(time:time,strength:accent,bass:i%4==0 ? 0.88:0.1,
                              high:0.42,layered:i%16==0 ? 0.93:0.12,pitch:Double(160+i%4*120))
        }
        let analysis = MusicAnalysis(events:raw,bpm:120)
        var counts: [Int] = []
        var run=PlayRecord(title:"Fixture",fingerprint:"song",mode:"Normal")
        run.skippedIncludedInMisses=true;run.perfect=3
        run.countMiss(shielded:false);run.countMiss(shielded:true)
        check(run.misses==2 && run.skipped==1 && abs(run.accuracy-60)<0.001,"Shield misses counted twice")
        run.updatedAt=Date(timeIntervalSince1970:1)
        var snapshot=ProgressBackup(history:[run])
        run.countMiss(shielded:true);run.updatedAt=Date(timeIntervalSince1970:2)
        snapshot.merge(ProgressBackup(history:[run]))
        check(snapshot.history.count==1 && snapshot.history[0].misses==3,"Continued run snapshot not replaced")
        var actual=PlayRecord(title:"Continued",fingerprint:"song",mode:"Normal")
        actual.skippedIncludedInMisses=true
        var ledger=MissLedger()
        check(ledger.register(7,shielded:false,record:&actual))
        check(!ledger.register(7,shielded:true,record:&actual),"Continue counted failed note twice")
        check(ledger.register(8,shielded:true,record:&actual))
        check(ledger.register(9,shielded:true,record:&actual))
        check(ledger.register(nil,shielded:false,record:&actual))
        check(actual.totalMisses==4 && actual.skipped==2,"Shield or paired misses disappeared")
        ledger.beginLap()
        check(ledger.register(7,shielded:false,record:&actual) && actual.totalMisses==5,"Next lap reused a counted note")
        let encoded=try! JSONEncoder().encode(actual)
        check((try! JSONDecoder().decode(PlayRecord.self,from:encoded)).totalMisses==5,"Misses lost on serialization")
        let pastel:[UInt8]=Array(repeating:[UInt8]( [228,216,222,255] ),count:100).flatMap{$0}
        let dark:[UInt8]=Array(repeating:[UInt8]( [24,45,17,255] ),count:100).flatMap{$0}
        let grey:[UInt8]=Array(repeating:[UInt8]( [120,120,120,255] ),count:100).flatMap{$0}
        check(CoverHueSelection.select(pastel) != nil,"Pastel cover ignored")
        check(CoverHueSelection.select(dark) != nil,"Dark colored cover ignored")
        check(CoverHueSelection.select(grey)==nil,"Neutral cover misclassified")
        check(CoverHarmony.distance(0.99,0.01)<0.03,"Circular hue distance")
        check(abs(CoverHarmony.secondary(primary:0.1,candidate:0.12)-0.19)<0.0001,"Similar hue needs an adjacent gradient color")
        check(abs(CoverHarmony.secondary(primary:0.1,candidate:0.6)-0.19)<0.0001,"Opposite hue should not interrupt analogous harmony")
        check(abs(CoverHarmony.secondary(primary:0.1,candidate:0.2)-0.2)<0.0001,"Nearby cover color discarded")
        check(CoverHarmony.distance(0.97,CoverHarmony.secondary(primary:0.97,candidate:nil))<0.10,"Hue wrap breaks harmony")
        var musicEvents:[MusicEvent]=[]
        for index in 0..<80 {
            var event=MusicEvent(time:1+Double(index)*0.5,strength:0.9)
            event.bass=0.9;event.high=0.8
            musicEvents.append(event)
        }
        let motion=MotionDesignTimeline(MusicAnalysis(events:musicEvents,bpm:120))
        let repeatedMotion=MotionDesignTimeline(MusicAnalysis(events:musicEvents,bpm:120))
        check(motion.frame(at:0.5)==nil,"Motion started before audio")
        check(motion.frame(at:1.1)?.entry==true,"First motion entry missing")
        check(Set(motion.cues.prefix(7).map(\.style)).count==7,"Shuffle bag omitted a composition")
        check(motion.cues.prefix(4).contains{$0.style==6},"Carousel starved by bass or treble")
        check(motion.cues.map(\.style)==repeatedMotion.cues.map(\.style),"Motion selection is not deterministic")
        for index in 1..<motion.cues.count {
            let current=motion.cues[index],previous=motion.cues[index-1]
            check(current.style != previous.style,"Motion repeated immediately")
            check(current.event.time-previous.event.time>=1.15,"Morph interrupted before completion")
            let frame=motion.frame(at:current.event.time)
            check(frame?.previousStyle==previous.style && frame?.phase==0,"Morph did not start from previous composition")
        }
        check(motion.frame(at:1.8)?.motionTime==1.8,"Motion clock froze between cues")
        check(motion.frame(at:44)==nil,"Motion persists through silence")
        // Synthetic contrast: a quiet phrase, rising activity, then a
        // sustained strong bass entrance. No semantic verse labels assumed.
        var phraseEvents:[MusicEvent]=[]
        for index in 0..<12 {
            var e=MusicEvent(time:Double(index)*0.5,strength:0.22)
            e.pitch=220;e.sustain=0.7
            phraseEvents.append(e)
        }
        for index in 0..<8 {
            var e=MusicEvent(time:6+Double(index)*0.25,strength:0.96)
            e.bass=0.95;e.layered=0.8;e.beatWeight=0.9
            phraseEvents.append(e)
        }
        for index in 0..<40 {
            var e=MusicEvent(time:8+Double(index)*0.25,strength:0.88)
            e.bass=0.75;e.high=0.65
            phraseEvents.append(e)
        }
        let directed=MotionDesignTimeline(MusicAnalysis(events:phraseEvents,bpm:120))
        check(directed.cues.first?.context.phrase == .calm,"Quiet phrase not recognized")
        check(directed.cues.contains{$0.context.phrase == .drop},"Strong sustained entrance not recognized")
        if let drop=directed.cues.first(where:{$0.context.phrase == .drop}) {
            check(drop.duration<0.6,"Drop morph too slow")
            let start=directed.frame(at:drop.event.time)
            let middle=directed.frame(at:drop.event.time+drop.duration/2)
            check(start?.impact==0 && (middle?.impact ?? 0)>0.9,"Drop accent envelope discontinuity or missing")
        }
        for index in 1..<directed.cues.count {
            let prior=directed.cues[index-1],next=directed.cues[index]
            check(next.event.time-prior.event.time>=prior.duration,"Phrase morph interrupted")
        }
        let blueInk=MotionDesignInk.palette(background:[SIMD3(0.35,0.78,0.98),SIMD3(0.46,0.91,1.0),SIMD3(0.25,0.40,0.86)],darkInk:true)
        let greenInk=MotionDesignInk.palette(background:[SIMD3(0.30,0.80,0.30),SIMD3(0.40,0.97,0.58),SIMD3(0.12,0.68,0.51)],darkInk:true)
        check(blueInk.count==3 && greenInk.count==3,"Missing motion ink roles")
        check(zip(blueInk,greenInk).allSatisfy{$0.0 != $0.1},"A motion accent stayed static across a palette change")
        let darkRGB=SIMD3<Double>(0.12,0.05,0.25)
        let brightInk=MotionDesignInk.palette(background:[darkRGB,darkRGB,darkRGB],darkInk:false)
        check(brightInk.allSatisfy{MotionDesignInk.luminance($0)>MotionDesignInk.luminance(darkRGB)},"Dark theme motion ink lacks contrast")
        let lightRGB=SIMD3<Double>(0.8,0.7,0.9)
        let darkInk=MotionDesignInk.palette(background:[lightRGB,lightRGB,lightRGB],darkInk:true)
        check(darkInk.allSatisfy{MotionDesignInk.luminance($0)<MotionDesignInk.luminance(lightRGB)},"Light theme motion ink lacks contrast")
        check(MotionDesignTimeline.presets == ["Motion Mix"],"Motion must be a single selectable effect")
        check(MotionDesignTimeline.compositions.count==7,"Internal compositions missing")
        for name in MotionDesignTimeline.compositions {
            check(MotionDesignTimeline.canonicalPreset(name)=="Motion Mix","Old motion selection not migrated")
        }
        check(MotionDesignTimeline.canonicalPreset("Classic")=="Classic","Legacy particle preference changed")
        check(BackdropVariation.preset("Classic",seed:12)=="Classic","Classic particles unavailable")
        let blue=CoverHarmony.hsv(0.66,0.95,0.8)
        check(CoverHarmony.bounded(blue,minimum:0.24).luminance>=0.23999,"Accent too dark")
        check(CoverHarmony.bounded(CoverHarmony.hsv(0.16,0.95,1),maximum:0.055).luminance<=0.05501,"Menu too bright")
        check(BackdropVariation.seed("abc")==BackdropVariation.seed("abc"),"Particle seed unstable")
        check(BackdropVariation.presets.contains(BackdropVariation.preset("Auto",seed:BackdropVariation.seed("song"))),"Invalid particle preset")
        check(Set((0..<18).map{BackdropVariation.shape("Mixed",index:$0,seed:2)}).count==6,"Particle shapes lack variation")
        let lines=TimedLyrics.parse("[offset:100]\n[00:02.30][00:12.500] first\n[00:04.0]\n[00:08.90] next")
        check(lines.count==4 && abs(lines[0].time-2.4)<0.001 && lines[1].text.isEmpty,"LRC parsing/offset")
        check(TimedLyrics.index(at:1,in:lines)==nil && TimedLyrics.index(at:9,in:lines)==2,"LRC active line")
        check(TimedLyrics.stamp(61.25)=="[01:01.25]","LRC timestamp serialization")
        let providerLRC = "[00:05:12] Hello world\n[00:08:00]"
        let realWordLRC = "[00:05.12]<00:05.12>Hello <00:05.60>world"
        func lyricRecord(_ title: String = "To the Moon", _ artist: String = "Björk",
                         _ album: String? = "The Album", _ duration: Double? = 179.5,
                         _ lyrics: String? = providerLRC, instrumental: Bool = false) -> OfflineSyncedLyrics.Recording {
            .init(trackName: title, artistName: artist, albumName: album, duration: duration, instrumental: instrumental, syncedLyrics: lyrics)
        }
        func matchedLyrics(_ rows: [OfflineSyncedLyrics.Recording], album: String = "The Album") -> String? {
            OfflineSyncedLyrics.match(rows, title: "To the Moon", artist: "Bjork", album: album, duration: 180)
        }
        check(matchedLyrics([lyricRecord()]) == providerLRC,"Verified colon-format LRC rejected or reformatted")
        check(abs(TimedLyrics.parse(providerLRC)[0].time - 5.12) < 0.001,"Player misread colon-format centiseconds")
        check(matchedLyrics([lyricRecord("To the Moon (Live)"),lyricRecord("To the Moon","Other Björk")]) == nil,"Wrong recording accepted")
        check(matchedLyrics([lyricRecord("To the Moon","Björk","The Album",185),lyricRecord("To the Moon","Björk","The Album",nil)]) == nil,"Unverified duration accepted")
        check(matchedLyrics([lyricRecord("To the Moon","Björk","The Album",180,"Plain words"),lyricRecord(instrumental:true)]) == nil,"Untimed or instrumental result accepted")
        check(matchedLyrics([lyricRecord("To the Moon","Björk","The Album",180,"[09:12.00] End")]) == nil,"Timestamp outside audio duration accepted")
        check(matchedLyrics([lyricRecord("To the Moon","Björk","The Album",180,realWordLRC)]) == realWordLRC,"Verified Enhanced LRC cues stripped")
        check(matchedLyrics([lyricRecord(),lyricRecord("To the Moon","Björk","Live Album",180,realWordLRC)]) == providerLRC,"Unrelated album outranked exact album")
        check(matchedLyrics([lyricRecord(),lyricRecord("To the Moon","Björk","Live Album",180,realWordLRC)],album:"") == nil,"Ambiguous album version silently selected")
        check(matchedLyrics([lyricRecord(),lyricRecord("To the Moon","Björk","The Album",180,realWordLRC)]) == nil,"Conflicting cue schedules silently selected")
        let providerPlain: OfflineSyncedLyrics.Recording = try! JSONDecoder().decode(OfflineSyncedLyrics.Recording.self, from: Data(
            #"{"trackName":"To the Moon","artistName":"Björk","albumName":"The Album","duration":180,"plainLyrics":"A plain verse","syncedLyrics":null}"#.utf8))
        check(matchedLyrics([providerPlain]) == nil,"verified plaintext presented as timed")
        check(OfflineSyncedLyrics.matchPlain([providerPlain], title:"To the Moon", artist:"Bjork", album:"The Album", duration:180)
              == "A plain verse","verified plain fallback not decoded")
        check(OfflineSyncedLyrics.matchPlain([providerPlain], title:"To the Moon (Live)", artist:"Bjork", album:"The Album", duration:180)
              == nil,"plain fallback selected wrong recording")
        let quick=[TimedLyricLine(time:1,text:"One"),TimedLyricLine(time:1.2,text:"Two"),TimedLyricLine(time:3,text:"Three")]
        check(LyricMotion.frame(at:0.9,rate:1,lines:quick)==nil,"Early lyric")
        let transition=LyricMotion.frame(at:1.1,rate:1,lines:quick)!
        check(transition.index==0 && abs(transition.progress-0.5)<0.001,"Short line transition must fit interval")
        check(LyricMotion.frame(at:1.2,rate:2,lines:quick)?.index==1,"Accelerated lyric selection drift")
        check(LyricMotion.eased(0,delay:0.24)==0 && LyricMotion.eased(1,delay:0.24)==1,"Stagger endpoints")
        check(LyricMotion.emphasis(0)>LyricMotion.emphasis(1),"Active lyric not emphasized")
        let vocals=TimedLyrics.parse("[00:05.00] First line\n[00:08.00]\n[00:20.00] Second line\n[00:23.00] Last line\n[00:45.00] Return")
        check(!TimedLyrics.hasWords("Untimed words"),"Plain lyrics must not animate")
        check(TimedLyrics.hasWords(vocals),"Timed words not detected")
        check(TimedLyrics.visibleIndex(at:4,in:vocals)==nil,"Lyrics before vocals")
        check(TimedLyrics.visibleIndex(at:6,in:vocals)==0,"Timed line missing")
        check(TimedLyrics.visibleIndex(at:10,in:vocals)==nil,"Lyrics during explicit instrumental cue")
        check(!TimedLyrics.connected(0,1,in:vocals) && !TimedLyrics.connected(1,2,in:vocals),"Leaked adjacent text across pause")
        check(TimedLyrics.connected(2,3,in:vocals),"Continuous phrases disconnected")
        check(TimedLyrics.visibleIndex(at:35,in:vocals)==nil,"Stale words during long gap")
        check(TimedLyrics.visibleIndex(at:55,in:vocals)==nil,"Stale words after final line")
        check(TimedLyrics.visibleIndex(at:45.1,in:vocals)==4,"Lyrics failed to resume")
        check(TimedLyrics.visibility(at:35,index:3,in:vocals,rate:2,reduced:false)==0,"Instrumental fade leaked")
        let enhanced=TimedLyrics.parse("[00:05.00]<00:05.00>hello <00:05.60>world\n[00:07.00]")
        check(enhanced.count==2 && enhanced[0].words.count==2,"Enhanced LRC timestamps lost")
        check(enhanced[0].text=="hello world","Inline tags leaked into lyrics")
        check(LyricWords.index(at:5.7,in:enhanced[0].words)==1,"Wrong current word")
        let estimated=LyricWords.schedule(TimedLyricLine(time:10,text:"I follow light"),end:13)
        check(estimated.count==3 && estimated[0].time==10 && estimated[2].time<13,"Estimated word timing exceeds line")
        check(LyricWords.index(at:9,in:estimated)==nil,"Word displayed before vocal cue")
        let lineOnly=LyricWords.displaySchedule(TimedLyricLine(time:10,text:"I follow light"),end:13)
        check(lineOnly.count==3 && lineOnly.allSatisfy{$0.time==10},"Untimed words got invented cues")
        check(LyricWords.exactSchedule(enhanced[0],end:7)==enhanced[0].words,"Real word cues changed")
        check(LyricWords.displaySchedule(enhanced[0],end:7)==enhanced[0].words,"Display ignored real cues")
        check(LyricWords.legacyAnimationSchedule(enhanced[0],end:7)==enhanced[0].words,"Legacy renderer moved real word times")
        let visual=LyricWords.legacyAnimationSchedule(TimedLyricLine(time:10,text:"I follow light"),end:13)
        check(visual.count==3 && visual[0].time==10 && visual[1].time>visual[0].time && visual[2].time>visual[1].time,"Pre-highlight visual sequence not restored")
        check(visual.allSatisfy{!$0.linked},"Line-only visual sequence masquerades as speech timing")
        let japanese = TimedLyrics.parse("[00:05.00]<00:05.00>ひかり<00:05.60>のなか")
        check(LyricWords.playerAnimationSchedule(japanese[0],end:7)==japanese[0].words,"Player word mode lost adjacent real CJK cues")
        check(LyricWords.playerAnimationSchedule(enhanced[0],end:7)==enhanced[0].words,"Player word mode changed real cues")
        check(LyricWords.playerAnimationSchedule(TimedLyricLine(time:10,text:"I follow light"),end:13)==visual,"Player word mode did not inherit game's line-only animation")
        let reference="[00:05.00] Hello bright world\n[00:08.00]\n[00:12.00] We keep moving\n[00:15.00]"
        let recognized="[00:05.10]<00:05.10>Hello <00:05.60>bright <00:06.20>world\n[00:12.10]<00:12.10>We <00:12.60>keep <00:13.10>moving"
        let aligned=LyricAlignment.align(reference:reference,recognized:recognized)
        check(aligned?.matched==6 && aligned?.linked==6,"Local alignment lost matching words")
        let partialReference="[00:05.00] Hello bright world\n[00:08.00]\n[00:12.00] We keep moving\n[00:15.00]"
        let partialSpeech="[00:05.10]<00:05.10>Hello <00:05.60>wrong <00:06.20>world\n[00:12.10]<00:12.10>We <00:12.60>keep <00:13.10>moving"
        let partial=LyricAlignment.align(reference:partialReference,recognized:partialSpeech)
        let partialLines=TimedLyrics.parse(partial?.lrc ?? "")
        check(partial?.linked==5 && partialLines.first?.text=="Hello bright world","Partial match discarded valid speech cues or changed lyrics")
        let repaired=LyricWords.displaySchedule(partialLines.first!,end:8)
        check(repaired.map{$0.time}==[5.10,5.10,6.20],"Partial line lost independent real word cues")
        check(repaired.map{$0.linked}==[true,false,true],"Unmatched word incorrectly marked as independently timed")
        check(LyricWords.legacyAnimationSchedule(partialLines.first!,end:8)==repaired,"Legacy visual fallback replaced partial real timestamps")
        check(TimedLyrics.needsWordTiming(partial?.lrc ?? ""),"Partial cue metadata lost on LRC round trip")
        let prefixed=TimedLyrics.parse("[00:05.00]I <00:05.30>can <00:05.60>feel <00:06.00>it")
        let prefixSchedule=LyricWords.displaySchedule(prefixed[0],end:7)
        check(prefixSchedule.map{$0.text}==["I","can","feel","it"] && prefixSchedule.map{$0.time}==[5,5.3,5.6,6],"Untagged prefix destroyed subsequent exact cues")
        check(!prefixSchedule[0].linked && prefixSchedule[1].linked,"Prefix cue mislabeled")
        let groupedSpeech=TimedLyrics.parse("[00:05.00]<00:05.10>I can <00:05.60>feel")
        let groupedSchedule=LyricWords.displaySchedule(groupedSpeech[0],end:7)
        check(groupedSchedule.map{$0.text}==["I","can","feel"] && groupedSchedule.map{$0.time}==[5.1,5.1,5.6],"Speech group didn't retain shared cue")
        check(groupedSchedule.map{$0.linked}==[true,false,true],"Group falsely claims per-word timing")
        check(partialLines.first(where:{$0.text=="We keep moving"})?.words.first?.time==12.10,"Confirmed audio cue moved")
        check(TimedLyrics.parse(aligned?.lrc ?? "").first?.text=="Hello bright world","Alignment changed reference text")
        check(LyricAlignment.align(reference:"Completely unrelated words",recognized:recognized)==nil,"Bad alignment accepted")
        let bagSize=KineticTransition.allCases.count
        let shuffledEffects=KineticTransition.shuffledSchedule(count:bagSize*6)
        check(shuffledEffects.count==bagSize*6,"Incomplete kinetic transition schedule")
        check(KineticTransition.choices.contains("Spring Type-In"),"Spring effect missing")
        for removed in ["Rise In","Scatter Assemble","Scramble Resolve"]{
            check(!KineticTransition.choices.contains(removed),"Removed reverse letter effect remains selectable")
            check(KineticTransition.normalizedSelection(removed)=="Spring Type-In","Legacy letter effect did not migrate to spring")
        }
        check(!KineticTransition.choices.contains("Slice Reveal"),"Removed effect remains selectable")
        check(KineticTransition(rawValue:"Cube Horizontal") == .cubeHorizontal,"Manual cube selection ignored")
        check(KineticTransition(rawValue:"Slice Reveal")==nil,"Legacy slice selection should fall back to Auto")
        for start in stride(from:0,to:bagSize*6,by:bagSize){
            check(Set(shuffledEffects[start..<start+bagSize].map{$0.rawValue}).count==bagSize,"Shuffle bag lost an effect")
        }
        check(zip(shuffledEffects,shuffledEffects.dropFirst()).allSatisfy{$0.0 != $0.1},"Adjacent transitions repeat")
        check(KineticMotion.accentIndices(["I","follow","the","light"]).count==1,"Short phrase has too many letter effects")
        check(KineticMotion.accentIndices(["We","are","running","through","the","night"]).count==2,"Long phrase should have only two letter effects")
        check(KineticMotion.accentIndices(["a","I"]).isEmpty,"Short words should not be fragmented")
        check(KineticMotion.curve(0)==0 && KineticMotion.curve(1)==1,"Kinetic endpoint mismatch")
        check(KineticMotion.curve(0.01)<0.00002 && 1-KineticMotion.curve(0.99)<0.00002,"Kinetic endpoint velocity too high")
        for i in 0..<24{
            var last=0.0
            for tick in 0...120{
                let next=KineticMotion.stagger(Double(tick)/120,index:i,count:24,spread:0.22)
                check(next>=last && next>=0 && next<=1,"Glyph animation is not monotonic")
                last=next
            }
            check(last==1,"Glyph never reaches final layout")
        }
        check(KineticMotion.duration(window:0.18,rate:1,preferred:0.64)==0.18,"Reveal overruns short audio cue")
        check(KineticMotion.duration(window:2,rate:2,preferred:0.64)==1.28,"Reveal ignores playback rate")
        check(KineticMotion.accentIndices(["We","are","running","through","the","night"],limit:0).isEmpty,"Disabled letter motion still active")
        check(KineticMotion.accentIndices(["We","are","running","through","the","night"],limit:1).count==1,"Single accent preference ignored")
        for target in [-120.0,0.0,120.0]{
            let start=KineticMotion.originPosition(targetX:target,targetY:0,originX:-80,originY:18,progress:0)
            let end=KineticMotion.originPosition(targetX:target,targetY:0,originX:-80,originY:18,progress:1)
            check(start.x == -80 && start.y == 18,"Letters do not share an origin")
            check(end.x == target && end.y == 0,"Letter does not settle at destination")
        }
        check(CinematicEffect.choices.count==4,"Cinematic effects missing")
        check(CinematicEffect.auto(line:-1) == .perspective,"Invalid cinematic effect index")
        // Serial letters: no future letters are visible and no two
        // letters travel simultaneously, even at 120 Hz.
        let firstLetter=KineticMotion.letterStep(0.10,count:5)
        check(firstLetter.completed==0 && abs(firstLetter.local-0.5)<0.00001,"Letters start together")
        let secondLetter=KineticMotion.letterStep(0.20,count:5)
        check(secondLetter.completed==1 && secondLetter.local==0,"Letter boundaries overlap")
        check(KineticMotion.letterStep(1,count:5).completed==5,"Letter sequence fails to finish")
        for count in 1...14{
            var previous=0
            for tick in 0...1200{
                let step=KineticMotion.letterStep(Double(tick)/1200,count:count)
                check(step.completed>=previous && step.completed<=count && step.local>=0 && step.local<1,"Invalid serial letter phase")
                previous=step.completed
            }
            check(previous==count,"Missing final glyph")
        }
        check(KineticMotion.letterDuration(count:10,window:2,rate:1)>1,"Long word enters too quickly")
        check(KineticMotion.letterDuration(count:10,window:0.25,rate:1)==0.25,"Letter sequence crosses lyric cue")
        check(KineticMotion.spring(0)==0 && KineticMotion.spring(1)==1,"Spring endpoint mismatch")
        check(KineticMotion.spring(0.25)>1,"Spring has no overshoot")
        check(KineticMotion.springDuration(count:5,window:0.3,rate:1)==0.3,"Spring overruns lyric cue")
        check(KineticMotion.springDuration(count:5,window:3,rate:1)<0.62,"Spring still too slow")
        check(KineticMotion.springCueWindow(start:1,next:1,rate:1)==0,"Simultaneous cue not handled")
        check(!KineticMotion.springCanAnimate(count:8,window:0.06,rate:1),"Unreadably short spring was not suppressed")
        check(!KineticMotion.springCanAnimate(count:8,window:0.15,rate:1),"Pre-highlight spring threshold changed")
        let simultaneous=LyricWords.displaySchedule(TimedLyricLine(time:10,text:"I follow light"),end:13)
        check(simultaneous.count==3 && simultaneous.allSatisfy{$0.time==10},"Line-only cue invented word timings")
        for i in simultaneous.indices{
            check(KineticMotion.nextDistinctCue(simultaneous,index:i,end:13)==13,"Simultaneous words got zero animation window")
        }
        let grouped=[TimedLyricWord(time:1,text:"I"),TimedLyricWord(time:1,text:"can"),TimedLyricWord(time:1.3,text:"love")]
        check(KineticMotion.nextDistinctCue(grouped,index:0,end:2)==1.3 && KineticMotion.nextDistinctCue(grouped,index:1,end:2)==1.3,"Shared word cue collapsed animation")
        let entry=KineticMotion.entryProgress(time:10.15,start:10,duration:0.4,reduced:false)
        check(entry>0 && entry<1,"Line-only entry must still animate")
        check(KineticMotion.entryProgress(time:0.99,start:1,duration:0.3,reduced:false)==0,"Animation leaked before audio cue")
        check(KineticMotion.entryProgress(time:0.99,start:1,duration:0.3,reduced:true)==0,"Reduced motion leaked before audio cue")
        check(KineticMotion.entryProgress(time:1.4,start:1.3,duration:0.4,reduced:false)>0,"Next word waited for previous animation")
        check(KineticMotion.entryProgress(time:1.5,start:1,duration:0.4,reduced:false)==1,"Animation failed to settle")
        let whole=KineticMotion.wholeWordDuration(start:1,next:1.08,end:2,rate:1)
        check(whole>=0.15 && whole<=0.34,"Short cue removed whole-word animation")
        check(KineticMotion.entryProgress(time:1.1,start:1,duration:whole,reduced:false)<1,"Whole word snapped to its final state")
        check(KineticMotion.entryProgress(time:1.1,start:1.08,duration:whole,reduced:false)>0,"Next word delayed by previous animation")
        check(KineticMotion.wholeWordDuration(start:1.95,next:2,end:2,rate:1)<=0.051,"Whole word animation exceeds line")
        for rate in [0.5,1.0,1.5,2.0]{
            for gap in [0.05,0.12,0.25,0.5,1.0,2.0]{
                for count in 3...14{
                    let budget=KineticMotion.springCueWindow(start:2,next:2+gap,rate:rate)
                    let duration=KineticMotion.springDuration(count:count,window:budget,rate:rate)
                    check(duration<=budget && budget<gap+0.0000001,"Spring spills into next word")
                    check(KineticMotion.springLetterPhase(1,index:count-1,count:count)>=0.999999,"Last letter unsettled at cue")
                }
            }
        }
        for count in 1...14{
            for i in 0..<count{
                check(KineticMotion.springLetterPhase(0,index:i,count:count)==0,"Premature spring glyph")
                check(KineticMotion.springLetterPhase(1,index:i,count:count)>=0.999999,"Spring glyph not settled")
                if i>0 {
                    let beforeStart=Double(i)*155/(460+Double(count-1)*155)*0.99
                    check(KineticMotion.springLetterPhase(beforeStart,index:i,count:count)==0,"Staggered glyph starts too soon")
                    check(KineticMotion.springLetterPhase(beforeStart,index:i-1,count:count)>0,"Stagger missing")
                }
            }
        }
        // Semantic highlighting uses the shipped local lexicon, not word
        // length, a random seed, audio timing or runtime network access.
        check(SemanticHighlighting.formCounts["en",default:0]>=1200 && SemanticHighlighting.formCounts["ru",default:0]>=2000,"Semantic lexicon missing")
        check(SemanticHighlighting.phraseCount>=380,"Semantic phrase dictionary incomplete")
        for form in ["can","CAN!","Can?","can't","can’t","cannot","could","couldn't","могу","МОГУ!","можешь","смогу","смогла","love","loved","loving","loves","broke","broken","cried","crying","went","gone","held","люблю","любила","любимого","сердцем","слёзами","забыла","ушёл","уйдёшь","влюбилась","свободными"]{
            check(SemanticHighlighting.candidate(form) != nil,"Missing semantic form: "+form)
        }
        check(SemanticHighlighting.normalize("слёзы")==SemanticHighlighting.normalize("СЛЕЗЫ!"),"Yo normalization failed")
        check(SemanticHighlighting.normalize("can’t")==SemanticHighlighting.normalize("CAN'T"),"Apostrophe normalization failed")
        for word in ["candy","canvas","heartfelt","сердцевина","светофор"]{
            check(SemanticHighlighting.candidate(word)==nil,"False semantic match: "+word)
        }
        check(SemanticHighlighting.candidate("больше")?.weight==6,"Amplifier confused with pain")
        let modalPlan=SemanticHighlighting.plan(["I can do it"])
        check(modalPlan.highlights[0]==Set([1]),"Modal expression failed")
        check(SemanticHighlighting.plan(["только ты"]).highlights[0]==Set([1]),"Context pronoun failed")
        check(SemanticHighlighting.plan(["I am you"]).count==0,"Neutral pronouns highlighted")
        check(SemanticHighlighting.plan(["The book is on the table."]).count==0,"Unknown words forced into budget")
        let lyricRows=Array(repeating:["I can't let you go","Моё сердце разбито","only you and me","love love love love"],count:20).flatMap{$0}
        let semantic=SemanticHighlighting.plan(lyricRows)
        check(semantic==SemanticHighlighting.plan(lyricRows),"Semantic selection not deterministic")
        check(Double(semantic.count)/Double(semantic.lexicalCount)<=0.30,"Semantic density exceeded")
        var semanticPositions:[Bool]=[]
        for (i,line) in lyricRows.enumerated(){
            for j in SemanticHighlighting.tokens(line).indices{semanticPositions.append(semantic.highlights[i].contains(j))}
        }
        for i in semanticPositions.indices{
            check(semanticPositions[i..<min(i+12,semanticPositions.count)].filter{$0}.count<=3,"Semantic local window exceeded")
            if i+2<semanticPositions.count{check(!(semanticPositions[i] && semanticPositions[i+1] && semanticPositions[i+2]),"Three adjacent semantic accents")}
        }
        check(SemanticHighlighting.cueHighlights(Set([1,3]),words:["I can't","let","you"])==[Set([1]),Set<Int>(),Set([0])],"Cue mapping changed segment IDs")
        check(SemanticHighlighting.plan(["", "。", "unknownword"]).count==0,"Empty semantic selection failed")
        for (word,kind) in [("RED!",LyricColorWord.red),("красными",.red),("синяя",.blue),("зелёных",.green),("фиолетовое",.violet),("золотую",.gold),("black",.black),("white",.white),("РАДУГОЙ",.rainbow),("радужное",.rainbow),("rainbow-colored",.rainbow),("multicolored",.rainbow)]{
            check(LyricColorWord.match(word)==kind,"Named color not recognized: "+word)
        }
        for word in ["tired","redemption","blueberry","greenhouse","красота","синтаксис"]{
            check(LyricColorWord.match(word)==nil,"False color substring: "+word)
        }
        let literal=LyricColorWord.plan("I see red and радужное небо")
        check(literal==[2:.red,4:.rainbow],"Color token indexes changed")
        check(LyricColorWord.cuePlan(literal,words:["I see","red","and радужное","небо"])==[[:],[0:.red],[1:.rainbow],[:]],"Color cue mapping changed")
        check(abs(LyricColorWord.rainbowHue(clock:0.5)-0.0625)<1e-8,"Rainbow cycles too quickly")
        check(LyricColorWord.rainbowHue(clock:0)==LyricColorWord.rainbowHue(clock:8),"Rainbow cycle not seamless")
        check(LyricColorWord.rainbowHue(clock:5,reduced:true)==0,"Reduced motion rainbow not frozen")
        check(LyricColorWord.namedFormCount>600 && LyricColorWord.namedPhraseCount>200,"Expanded color resource missing")
        check(LyricColorWord.match("emerald")?.hex==0x50C878,"Emerald shade missing")
        check(LyricColorWord.match("sapphire")?.hex==0x0F52BA,"Sapphire shade missing")
        check(LyricColorWord.match("аметистовый")?.hex==0x9966CC,"Amethyst shade missing")
        check(LyricColorWord.plan("dark blue")[1]?.hex==0x172D72,"Compound shade lost")
        check(LyricColorWord.plan("a rose in the garden").isEmpty,"Flower interpreted as color")
        check(LyricColorWord.rainbowPhase(clock:0)==LyricColorWord.rainbowPhase(clock:8),"Three-stop cycle not seamless")
        check(LyricColorWord.rainbowPhase(clock:4,reduced:true)==0,"Rainbow ignores reduced motion")
        for value in [0.05,0.12,0.22]{
            let accent=LyricAccentVisibility.colored(value,enabled:true)
            check(accent>=0.5 && accent<=0.82,"Accent opacity is too faint or strong")
            check(abs(accent*LyricAccentVisibility.normalRatio(value,enabled:true)-value)<1e-8,"Normal lyric visibility changed")
            check(LyricAccentVisibility.colored(value,enabled:false)==value,"Disabled accent changed lyric visibility")
        }
        let hues=LyricAccentVisibility.rainbowOffsets(clock:0)
        check(hues.count==3 && abs(hues[2]-hues[0])>0.29,"Rainbow stops too similar")
        check(LyricAccentVisibility.rainbowOffsets(clock:0)==LyricAccentVisibility.rainbowOffsets(clock:8),"Rainbow loop discontinuity")
        let design=KineticLayout.rows(["Design","beyond","the","obvious"])
        check(design.flatMap{$0.indices}==[0,1,2,3],"Kinetic layout changed word order")
        check(design.filter{$0.emphasis}.count==1,"Missing typographic hierarchy")
        check(KineticLayout.rows([]).isEmpty,"Empty layout")
        check(TimedLyrics.needsWordTiming("[00:05.00] Hello bright world"),"Missing word timestamps not detected")
        check(!TimedLyrics.needsWordTiming(recognized),"Complete word timing unnecessarily transcribed")
        var legacy=PlayRecord(title:"Legacy",fingerprint:"song",mode:"Normal")
        legacy.perfect=3;legacy.misses=1;legacy.skipped=1
        check(abs(legacy.accuracy-60)<0.001,"Legacy accuracy changed")
        var backup=ProgressBackup(tracks:["song":ProgressEntry(best:10,completions:1,records:["Normal":10],clears:["Normal":1])])
        backup.merge(ProgressBackup(tracks:["song":ProgressEntry(best:30,completions:2,records:["Normal":20],clears:["Normal":2])]))
        check(backup.tracks["song"]?.best==30 && backup.tracks["song"]?.clears["Normal"]==2)
        var devA=ProgressEntry(best:0,completions:10,records:[:],clears:["Normal":10],lastPlayed:nil)
        var devB=devA
        for _ in 0..<3{devA.incrementClear(key:"Classic|Normal|2|test",device:"A")}
        for _ in 0..<4{devB.incrementClear(key:"Classic|Normal|2|test",device:"B")}
        devA.merge(devB);devA.merge(devB)
        check(devA.completions==17 && devA.clears["Classic|Normal|2|test"]==7,"Concurrent clears lost")
        let keyA=RecordIdentity.key(.classic,.normal,hash:"a"),keyB=RecordIdentity.key(.adaptive,.normal,hash:"b")
        check(keyA != keyB && RecordIdentity.best([keyA:99,"Normal":1000],engine:.adaptive,mode:.normal)==0)
        check(TimingRules.points(clock:TimingRules.eventClock(1.13,delay:0.04,rate:1),noteTime:1)==3)
        check(!HoldRules.qualifies(HoldRules.fraction(elapsed:0.1,required:1)) && HoldRules.qualifies(0.8))
        for mode in Difficulty.allCases{
            let h=Note(id:0,time:2,lane:1,hold:1,scrollSpeed:mode.scrollSpeed)
            let x=0.375,y=TileRules.hitY
            let tail=2+(y-TileRules.top(h,at:2))/h.scrollSpeed
            check(TileRules.holdContact(h,at:2,x:x,y:y),"Correct hold rejected")
            check(TileRules.holdContact(h,at:tail,x:x,y:y),"Natural tail rejected")
            check(!TileRules.holdContact(h,at:2,x:0.875,y:y),"Hold survived cross-lane drag")
            check(!TileRules.holdContact(h,at:2,x:x,y:-0.01),"Hold survived off-board drag")
            check(!TileRules.holdContact(h,at:tail+0.05,x:x,y:y),"Hold survived outside moving tail")
        }
        let slide=Note(id:0,time:2,lane:1,hold:1,slide:1)
        let sy=TileRules.hitY
        check(TileRules.holdContact(slide,at:2,x:TileRules.xCenter(slide,at:2,y:sy),y:sy),"Slide path contact rejected")
        check(!TileRules.holdContact(slide,at:2,x:0.99,y:sy),"Slide survived off-path drag")
        let fixture=EditableMap(fingerprint:"song",mode:"Normal",duration:10,notes:[Note(id:8,time:2,lane:1),Note(id:7,time:1,lane:0)])
        let restored=try! JSONDecoder().decode(EditableMap.self,from:JSONEncoder().encode(fixture))
        check(restored.normalized(for:.normal).map{$0.id}==[0,1])
        check(restored.normalized(for:.normal).map{$0.time}==[1,2])
        check(TimingRules.label(-80)=="EARLY" && TimingRules.label(80)=="LATE" && TimingRules.label(20)=="ON BEAT")
        check(abs(TimingRules.correction(100,rate:1.5)-0.15)<1e-8)
        check(TimingRules.median([10,30,20,40])==25)
        for mode in Difficulty.allCases {
            let notes = TileRules.chart(analysis,duration:90,difficulty:mode)
            check(!notes.isEmpty)
            let report=ChartReport.inspect(notes,duration:90,mode:mode,analysis:analysis)
            check(report.valid,report.issues.joined(separator:", "))
            check(report.notes==notes.count && report.taps+report.holds==report.notes)
            counts.append(notes.count)
            let times = Set(raw.map(\.time))
            for n in notes {
                check(times.contains(n.time))
                check(n.height==0.225 && n.height==mode.noteHeight)
                check(n.scrollSpeed==mode.scrollSpeed)
                check(TileRules.contains(n,at:n.time,y:TileRules.hitY))
                for f in stride(from:0.0,through:1.0,by:0.05) {
                    let x = Double(n.lane)+TileRules.pathOffset(n,fraction:f)
                    check(x>=0 && x<=3)
                }
                if n.chord {
                    guard let partner = TileRules.partner(of:n,in:notes) else { preconditionFailure("Missing pair") }
                    check(abs(partner.lane-n.lane)==2)
                    check(partner.hold==n.hold)
                    check(partner.pathOffsets==n.pathOffsets)
                }
            }
            for (prev,next) in zip(notes,notes.dropFirst()) where next.time>prev.time {
                check(TileRules.bottom(next,at:0)<TileRules.top(prev,at:0))
            }
            print("\(mode.rawValue): \(notes.count) actual-onset tiles")
        }
        if !(counts[0]<counts[1] && counts[1]<counts[2] && counts[2]<counts[3] && counts[3]>=counts[1]*2) {
            print("Unexpected density counts: \(counts)"); exit(1)
        }
        // Dense percussion with sustained melody: the chart must retain holds,
        // never generate adjacent pairs, and keep the original attack timestamps.
        var mixed: [MusicEvent] = []
        for i in 0..<250 {
            let time = Double(i)*0.23
            let strength: Double = i%4==0 ? 0.95 : 0.66
            let sustain: Double = i%16==0 ? 1.2 : 0
            let event = MusicEvent(time:time,strength:strength,bass:0.7,high:0.8,layered:0.95,sustain:sustain,pitch:440)
            mixed.append(event)
        }
        for mode in Difficulty.allCases {
            let chart = TileRules.chart(MusicAnalysis(events:mixed,bpm:130),duration:58,difficulty:mode)
            check(chart.contains{$0.hold>=0.32},"Sustained melody disappeared")
            for n in chart where n.chord {
                check(abs(TileRules.partner(of:n,in:chart)!.lane-n.lane)==2)
            }
            let rows = Dictionary(grouping:chart,by:{$0.time}).sorted{$0.key<$1.key}
            for (prev,next) in zip(rows,rows.dropFirst()) {
                check(Set(prev.value.map { $0.lane }).isDisjoint(with:next.value.map { $0.lane }))
                if prev.value.count==2 && next.value.count==2 {
                    check(prev.value.allSatisfy{$0.hold>0} && next.value.allSatisfy{$0.hold>0})
                }
                check(TileRules.bottom(next.value[0],at:0)<TileRules.top(prev.value[0],at:0))
            }
        }
        // Low-register attacks must not overload the left hand in Engine II.
        let low=MusicAnalysis(events:(0..<320).map{i in
            MusicEvent(time:Double(i)*0.55,strength:0.93,bass:0.85,high:0.1,layered:0.1,sustain:i%12==0 ? 1.1:0,pitch:135,motion:[0,1,0,1])
        },bpm:109)
        for mode in Difficulty.allCases{
            let a=TileRules.chart(low,duration:177,difficulty:mode,engine:.classic)
            let b=TileRules.chart(low,duration:177,difficulty:mode,engine:.adaptive)
            let report=ChartReport.inspect(b,duration:177,mode:mode,analysis:low)
            check(report.valid,report.issues.joined(separator:", "))
            check(Set(b.map(\.time)).isSubset(of:Set(low.events.map(\.time))),"Engine II invented attack times")
            let left=report.laneCounts.prefix(2).reduce(0,+)
            let right=report.laneCounts.suffix(2).reduce(0,+)
            check(abs(left-right)<=max(4,b.count/10),"Unbalanced hands")
            check(report.straightHoldRows>=report.diagonalRows+report.zigzagRows,"Too many moving hold rows")
            check(report.holdRows==report.straightHoldRows+report.diagonalRows+report.zigzagRows,"Incorrect hold row counts")
            check(report.laneCounts.allSatisfy{$0>0},"Unused lane")
        }
        for mode in Difficulty.allCases{
            let map=TileRules.chart(MusicAnalysis(events:mixed,bpm:130),duration:58,difficulty:mode,engine:.adaptive)
            check(ChartReport.inspect(map,duration:58,mode:mode,analysis:MusicAnalysis(events:mixed,bpm:130)).valid,"Adaptive paired rows invalid")
        }
        let malformed=[Note(id:0,time:1,lane:0,chord:true),Note(id:1,time:1,lane:1,chord:true)]
        check(!ChartReport.inspect(malformed,duration:5,mode:.normal,analysis:analysis).valid,"Adjacent pair accepted")
        let overlap=[Note(id:0,time:1,lane:0,hold:1),Note(id:1,time:1.2,lane:2)]
        check(!ChartReport.inspect(overlap,duration:5,mode:.normal,analysis:analysis).valid,"Overlap accepted")
        let sparse = MusicAnalysis(events:[
            MusicEvent(time:0.2,strength:0.95,bass:0.8,high:0.8,layered:0.98,sustain:1.4,pitch:300,motion:[0,1,0,1]),
            MusicEvent(time:2.2,strength:0.9,pitch:400),
            MusicEvent(time:5.7,strength:0.8,pitch:600)
        ],bpm:nil)
        let holds = TileRules.chart(sparse,duration:8,difficulty:.expert)
        check(holds.contains{$0.hold>0 && $0.bends.count>2 && $0.chord},"Double zigzag missing")
        // Real two-phrase attacks must still create the older double-hold series.
        let series = MusicAnalysis(events:[
            MusicEvent(time:0.3,strength:0.98,bass:0.9,layered:0.99,sustain:0.9,pitch:300,motion:[0,1,0,1]),
            MusicEvent(time:1.6,strength:0.95,bass:0.8,layered:0.98,sustain:0.8,pitch:420),
            MusicEvent(time:3.0,strength:0.8,pitch:250),
            MusicEvent(time:4.2,strength:0.8,pitch:440)
        ],bpm:nil)
        let paired = TileRules.chart(series,duration:6,difficulty:.normal)
        print("Paired hold fixture: \(paired.map { "\($0.time)/\($0.lane)/\($0.hold)" })")
        check(paired.filter{$0.chord && $0.hold>0}.count==4,"Paired hold series missing")
        check(paired.filter{$0.chord && $0.bends.count>2}.count==2,"Parallel zigzag missing")
        let single = MusicAnalysis(events:[
            MusicEvent(time:0.5,strength:0.9,sustain:1.2,pitch:440,motion:[0,-1,0,-1]),
            MusicEvent(time:2.4,strength:0.85,pitch:550)
        ],bpm:nil)
        let singleChart = TileRules.chart(single,duration:4,difficulty:.normal)
        check(singleChart.contains{$0.hold>0 && $0.bends.count>2 && !$0.chord},"Single zigzag missing")
        let diagonal = MusicAnalysis(events:[
            MusicEvent(time:0.5,strength:0.9,sustain:1.2,pitch:440,motion:[0,1]),
            MusicEvent(time:2.4,strength:0.85,pitch:550)
        ],bpm:nil)
        check(TileRules.chart(diagonal,duration:4,difficulty:.normal).contains{$0.isSlide && $0.bends.count==2 && !$0.chord},"Diagonal slide missing")
        check(holds.allSatisfy{[0.2,2.2,5.7].contains($0.time)})
        check(TileRules.chart(MusicAnalysis(events:[],bpm:nil),duration:8).isEmpty)
        // Exercise the real DSP with separated bursts and an intervening silence.
        let sr = 22050.0
        var samples = Array(repeating:Float(0),count:Int(sr*5))
        let hits = [0.43,0.93,1.43,1.93,3.43,3.93,4.43]
        for time in hits {
            let start = Int(time*sr)
            for i in 0..<Int(sr*0.08) {
                let x = Double(i)/sr
                let wave = sin(2*Double.pi*95*x)+0.4*sin(2*Double.pi*2400*x)
                samples[start+i] += Float(0.35*wave*exp(-x*65))
            }
        }
        let detected = MusicAnalyzer.analyze(samples,sampleRate:sr)
        var offset=0
        let streamed=try! MusicAnalyzer.analyzeStreaming(sampleCount:samples.count,sampleRate:sr,nextChunk:{
            let end=min(samples.count,offset+3179)
            let chunk=Array(samples[offset..<end]);offset=end;return chunk
        })
        check(streamed.events.map(\.time)==detected.events.map(\.time) && streamed.bpm==detected.bpm,"Streaming analysis changed event timing")
        print("Detected synthetic attacks: \(detected.events.map(\.time))")
        for hit in hits {
            if !detected.events.contains(where:{abs($0.time-hit)<0.09}) { print("Missed synthetic attack \(hit)"); exit(1) }
        }
        if detected.events.contains(where:{$0.time>2.2 && $0.time<3.2}) { print("Unexpected onset in silent region"); exit(1) }
        check(MusicAnalyzer.analyze(Array(repeating:0,count:22050),sampleRate:sr).events.isEmpty)
        check(ShieldRules.remaining(2,elapsed:0.5) == 1.5)
        check(ShieldRules.remaining(0.1,elapsed:0.2) == 0)
        var clock = SmoothSongClock()
        clock.reset(audio:0,host:0)
        var previous = 0.0
        for frame in 1...1200 {
            let time = Double(frame)/120
            let measured = floor(time*60)/60
            let next = clock.advance(audio:measured,host:time)
            check(next >= previous && abs(next-time)<0.04)
            previous = next
        }
        check(RunTempo.medalProgress(lap:0,progress:1) == 0.5)
        check(RunTempo.medalProgress(lap:1,progress:0) == 0.5)
        check(RunTempo.medalProgress(lap:1,progress:1) == 1)
        check(RunTempo.medalProgress(lap:12,progress:0) == 1)
        check(RunTempo.rate(lap:0) == 1)
        check(RunTempo.rate(lap:1) == 1.25)
        check(RunTempo.rate(lap:2,progress:0.5) > RunTempo.rate(lap:2))
        check(RunTempo.rate(lap:3) >= RunTempo.rate(lap:2,progress:1))
        check(RunTempo.rate(lap:100) == 2)
        for i in 1...SlideCheckpoints.count {
            let at = SlideCheckpoints.position(i)
            check(SlideCheckpoints.passed(at-0.001) == i-1)
            check(SlideCheckpoints.passed(at) == i)
        }
        for rate in [1.25,1.5,2.0] {
            var fastClock = SmoothSongClock()
            fastClock.reset(audio:0,host:0)
            for frame in 1...1200 {
                let host = Double(frame)/120
                let time = host*rate
                let measured = floor(time*60)/60
                let next = fastClock.advance(audio:measured,host:host,rate:rate)
                check(abs(next-time)<0.04)
            }
        }
        let zig = Note(id:0,time:3,lane:0,hold:2,slide:1,bends:[0,1,0,1,0])
        check(TileRules.pathOffset(zig,fraction:0.25)==1)
        check(TileRules.pathOffset(zig,fraction:0.5)==0)
        check(SlideCheckpoints.passed(1,count:zig.arrowCount)==8)

        let makeStem: (String, Int, Double) -> EnsembleRolePlanner.StemChart = { stem, count, offset in
            let notes=(0..<count).map { index in
                Note(id:index,time:Double(index)*1.1+offset,lane:index%4,scrollSpeed:0.55)
            }
            return EnsembleRolePlanner.StemChart(stem:stem,notes:notes)
        }
        let fourStems=[makeStem("vocals",16,0),makeStem("drums",12,0.1),
                       makeStem("bass",8,0.2),makeStem("other",6,0.3)]
        for playerCount in 2...4 {
            let players=(1...playerCount).map{"player-\($0)"}
            guard let assignments=EnsembleRolePlanner.assign(fourStems,players:players) else {
                print("Ensemble planner rejected \(playerCount) players");exit(1)
            }
            check(assignments.count==playerCount && assignments.allSatisfy{$0.notes==nil && !$0.stems.isEmpty},
                  "Whole-stem distribution failed for \(playerCount) players")
            check(Set(assignments.flatMap{$0.stems})==Set(["vocals","drums","bass","other"]),
                  "An active instrument was lost or assigned twice")
        }
        let threeActive=[makeStem("vocals",16,0),makeStem("drums",12,0.1),makeStem("bass",8,0.2)]
        guard let fourPlayerSplit=EnsembleRolePlanner.assign(threeActive,players:["p1","p2","p3","p4"]) else {
            print("Ensemble planner could not split three active stems for four players");exit(1)
        }
        check(fourPlayerSplit.count==4 && fourPlayerSplit.allSatisfy{$0.notes != nil && !($0.notes?.isEmpty ?? true)},
              "A player received an empty split chart")
        let vocalParts=fourPlayerSplit.filter{$0.stems==["vocals"]}
        check(vocalParts.count==2 && Set(vocalParts.compactMap{$0.part})==Set(["1/2","2/2"]),
              "Split stem labels are incomplete")
        let oneStem=makeStem("vocals",20,0)
        guard let fourWaySplit=EnsembleRolePlanner.assign([oneStem],players:["p1","p2","p3","p4"]) else {
            print("Ensemble planner could not split one active stem into four parts");exit(1)
        }
        let sourceTimes=Set(oneStem.notes.map{$0.time})
        let assignedTimes=fourWaySplit.flatMap{$0.notes ?? []}.map{$0.time}
        check(fourWaySplit.count==4 && assignedTimes.count==oneStem.notes.count &&
              Set(assignedTimes)==sourceTimes,"Split charts duplicated or lost note rows")
        check(fourWaySplit.allSatisfy{assignment in
            assignment.notes?.enumerated().allSatisfy{$0.offset==$0.element.id} ?? false
        },"Split chart note IDs were not reindexed")
        let chordStem=EnsembleRolePlanner.StemChart(stem:"vocals",notes:[
            Note(id:0,time:0,lane:0,chord:true),Note(id:1,time:0,lane:2,chord:true),
            Note(id:2,time:1,lane:1),Note(id:3,time:2,lane:0),Note(id:4,time:3,lane:2)
        ])
        guard let chordSplit=EnsembleRolePlanner.assign([chordStem],players:["p1","p2"]) else {
            print("Ensemble planner rejected a split chord chart");exit(1)
        }
        let chordOwners=chordSplit.filter{($0.notes ?? []).contains(where:{$0.time==0})}
        check(chordOwners.count==1 && chordOwners[0].notes?.filter{$0.time==0}.count==2,
              "A simultaneous chord was split between players")
        check(EnsembleRolePlanner.assign([makeStem("vocals",1,0)],players:["p1","p2"])==nil,
              "An unsplittable one-row song was accepted")
        check(EnsembleRolePlanner.assign(fourStems,players:["only-one"])==nil,
              "A one-player Ensemble room was accepted")
        check(EnsembleRolePlanner.assign(fourStems,players:["1","2","3","4","5"])==nil,
              "A five-player Ensemble room was accepted")

        for (level,xp) in PlayerLevel.milestones {
            check(PlayerLevel.threshold(level)==xp)
            check(PlayerLevel.level(xp)==level)
            if level>1{check(PlayerLevel.level(xp-1)==level-1)}
        }
        for level in 2...100{check(PlayerLevel.threshold(level)>PlayerLevel.threshold(level-1))}
        check(PlayerLevel.level(0)==1 && PlayerLevel.level(1_000_000)==100)
        print("Chart spacing, XP level milestones, Ensemble 2–4 player distribution, split stems, zigzag bounds, paired paths, slide checkpoints and audio clock passed")
    }
}
