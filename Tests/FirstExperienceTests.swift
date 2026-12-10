import Foundation

@main
struct FirstExperienceTests {
    static func main() {
        precondition(FirstExperienceState.shouldPresent(completed: false, hasLibrary: false, signedIn: false))
        precondition(!FirstExperienceState.shouldPresent(completed: true, hasLibrary: false, signedIn: false))
        precondition(!FirstExperienceState.shouldPresent(completed: false, hasLibrary: true, signedIn: false))
        precondition(!FirstExperienceState.shouldPresent(completed: false, hasLibrary: false, signedIn: true))
        let first = FirstExperienceState.marking("import", in: "")
        let second = FirstExperienceState.marking("source", in: first)
        precondition(FirstExperienceState.marking("import", in: second) == second)
        precondition(FirstExperienceState.seen(second) == Set(["import", "source"]))
        precondition(FirstExperienceState.removing(["import"], from: second) == "source")
        precondition(FirstExperienceState.removing(["source"], from: "source").isEmpty)
    }
}
