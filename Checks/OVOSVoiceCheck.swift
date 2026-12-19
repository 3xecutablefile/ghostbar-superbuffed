import Foundation

@main
struct OVOSVoiceCheck {
    @MainActor static func main() {
        precondition(OVOSGate(phrase: " __ ") == nil)
        var gate = OVOSGate(phrase: "Hey Ghost")!
        let wake = Data(#"{"type":"recognizer_loop:wakeword","data":{"utterance":"hey_ghost"}}"#.utf8)
        let wrong = Data(#"{"type":"recognizer_loop:wakeword","data":{"wakeword":"other"}}"#.utf8)
        let ask = Data(#"{"type":"recognizer_loop:utterance","data":{"utterances":[" test ","alternative"]}}"#.utf8)
        let stop = Data(#"{"type":"mycroft.stop","data":{}}"#.utf8)
        precondition(gate.consume(Data([0xff]), now: 0) == nil)
        precondition(gate.consume(Data(count: 65537), now: 0) == nil)
        precondition(gate.consume(wrong, now: 0) == nil)
        precondition(gate.consume(ask, now: 0) == nil)
        precondition(gate.consume(wake, now: 1) == .wake)
        precondition(gate.consume(wake, now: 1.1) == nil)
        precondition(gate.consume(ask, now: 1.2) == .question("test"))
        precondition(gate.consume(wake, now: 1.3) == nil)
        precondition(gate.consume(ask, now: 1.4) == nil)
        precondition(gate.consume(wake, now: 2) == .wake)
        precondition(gate.consume(ask, now: 17) == nil)
        precondition(gate.consume(wake, now: 18) == .wake)
        precondition(gate.consume(stop, now: 19) == .cancel)
        precondition(gate.consume(ask, now: 20) == nil)
        precondition(gate.consume(wake, now: 21) == .wake)
        gate.disarm()
        precondition(gate.consume(ask, now: 22) == nil)

        var stream = VoiceSentences()
        precondition(stream.take("Cost: 2.50", final: false).isEmpty)
        precondition(stream.take("Cost: 2.50. More", final: false) == ["Cost: 2.50."])
        precondition(stream.take("Cost: 2.50. More", final: false).isEmpty)
        precondition(stream.take("Cost: 2.50. More? Yes! End", final: false) == ["More?", "Yes!"])
        precondition(stream.take("Cost: 2.50. More? Yes! End", final: true) == ["End"])
        precondition(stream.take("Cost: 2.50. More? Yes! End", final: true).isEmpty)
        let service = OVOSVoiceService()
        precondition(!service.start(wakePhrase: "  "))
        service.stop()
        print("OVOS voice checks passed")
    }
}
