import Foundation

@main
struct OrbHUDCheck {
    static func require(_ value: Bool, _ message: String) {
        guard value else { fatalError(message) }
    }

    static func main() {
        checkOrbStateMachine()
        checkFnControlUltronFlow()
        checkOpenCodeParsing()
        checkEscaping()
        print("Orb HUD, Fn+Control Ultron, and OpenCode prompt checks passed")
    }

    static func checkOrbStateMachine() {
        var hud = OrbHUDMachine()
        require(hud.phase == .idle, "Orb HUD starts idle")

        hud.startListening()
        require(hud.phase == .listening(transcript: "", level: 0), "A turn enters listening")
        require(hud.phase.label == "Listening…", "Listening shows the live prompt")

        hud.updateLevel(0.4)
        hud.updateTranscript("open Spotify")
        require(hud.phase == .listening(transcript: "open Spotify", level: 0.4),
                "Listening keeps the live transcript preview")
        require(hud.phase.label == "open Spotify", "Transcript preview replaces the Listening label")

        hud.beginWorking("Opening Spotify…")
        require(hud.phase == .working(status: "Opening Spotify…"), "Listening moves into working with live status")
        require(hud.phase.label == "Opening Spotify…", "Working shows the action status")
        require(hud.phase.showsRings, "Working morphs the orb into counter-rotating rings")

        hud.beginWorking("Prompting OpenCode…")
        require(hud.phase == .working(status: "Prompting OpenCode…"), "Working status can update in place")

        hud.beginSpeaking()
        require(hud.phase == .speaking, "Talk-back moves working into speaking")
        require(hud.phase.showsSynapses, "Speaking drives the neural-synapse orb")

        hud.finish("Spotify is open.")
        require(hud.phase == .done(message: "Spotify is open."), "Speaking finishes with a crisp confirmation")
        require(hud.phase.label == "Spotify is open.", "Done shows the confirmation text")

        hud.reset()
        require(hud.phase == .idle, "The orb returns to idle after done")

        hud.beginWorking("Clicking…")
        require(hud.phase == .idle, "Working cannot start from idle")
        hud.startListening()
        hud.beginWorking("Dragging…")
        hud.finish("Done.")
        hud.reset()
        require(hud.phase == .idle, "A second turn also returns to idle")
    }

    static func checkFnControlUltronFlow() {
        require(GhostbarVoiceSettings.defaults.fnHoldTrigger == .fnControl,
                "Hold Fn + Control is the Ultron trigger")
        require(GhostbarVoiceSettings.defaults.voiceTalkBackEnabled, "Voice talk-back is enabled by default")
        require(GhostbarVoiceSettings.defaults.fnHoldMode == .action,
                "Fn + Control defaults to Voice-to-Action")

        var hud = OrbHUDMachine()
        hud.startListening(level: 0.2)
        require(hud.phase.showsWaveform, "Holding Fn + Control shows the live mic waveform")
        hud.updateTranscript("where is the button to open the grok bot")
        require(hud.phase.label.contains("grok bot"), "Releasing Fn + Control shows the Whisper transcript in the pill")
        hud.beginWorking("Finding on screen…")
        require(hud.phase == .working(status: "Finding on screen…"),
                "Nūs highlight work morphs the orb into counter-rotating rings")
        require(hud.phase.showsRings, "Finding on screen uses the working rings")
        hud.beginSpeaking()
        require(hud.phase.showsSynapses, "Talk-back pulses orb synapses")
        hud.finish("Right here — click Open Grok Bot")
        require(hud.phase.label == "Right here — click Open Grok Bot",
                "The orb shows the short Nūs pointer before fading out")
        hud.reset()
        require(hud.phase == .idle, "The Ultron orb returns to idle with no always-on wake listener")
    }

    static func checkOpenCodeParsing() {
        let simple = OpenCodePromptParser.parse("prompt opencode to fix tests")
        require(simple?.task == "fix tests" && simple?.folderName == nil, "prompt opencode to <task> extracts the task")

        let folder = OpenCodePromptParser.parse("ask opencode in test1 to fix tests")
        require(folder?.task == "fix tests" && folder?.folderName == "test1",
                "ask opencode in <folder> to <task> extracts both fields")

        let claude = OpenCodePromptParser.parse("prompt Claude to make an ad in folder test1")
        require(claude?.task.lowercased() == "make an ad" && claude?.folderName == "test1",
                "prompt claude ... in folder <name> is accepted as an OpenCode alias")

        let trailing = OpenCodePromptParser.parse("Ask OpenCode to write a README in Documents")
        require(trailing?.folderName?.lowercased() == "documents", "A trailing folder name is captured")

        require(OpenCodePromptParser.parse("open Spotify") == nil, "Ordinary Hands commands are not OpenCode prompts")
        require(VoiceActionRouter.plan(utterance: "prompt opencode to fix tests", selectedText: "", appName: "Finder").kind == .openCode,
                "OpenCode prompts take the first-class voice action")
        require(VoiceActionRouter.plan(utterance: "prompt claude to make an ad in folder test1", selectedText: "", appName: "Finder").kind == .openCode,
                "Spoken Claude aliases route to OpenCode")

        let home = "/Users/tester"
        let resolved = OpenCodePromptParser.resolveFolder("test1", home: home) { path in
            path == "/Users/tester/Desktop/test1"
        }
        require(resolved == "/Users/tester/Desktop/test1", "Folder names resolve under Desktop")
        require(OpenCodePromptParser.resolveFolder("missing", home: home, isDirectory: { _ in false }) == nil,
                "Unknown folders do not invent a path")
        require(OpenCodePromptParser.resolveFolder(nil, home: home, isDirectory: { $0 == home }) == home,
                "A missing folder name falls back to home")
    }

    static func checkEscaping() {
        require(OpenCodePromptParser.shellQuote("plain") == "'plain'", "Safe shell words are single-quoted")
        require(OpenCodePromptParser.shellQuote("a'b") == "'a'\\''b'", "Single quotes in paths are escaped")
        require(OpenCodePromptParser.shellQuote("foo; rm -rf /") == "'foo; rm -rf /'",
                "Shell metacharacters stay inside quotes")
        require(OpenCodePromptParser.appleScriptQuote("say \"hi\"") == "\"say \\\"hi\\\"\"",
                "AppleScript quotes are escaped")
        require(OpenCodePromptParser.appleScriptQuote("a\\b") == "\"a\\\\b\"",
                "AppleScript backslashes are escaped")

        let command = OpenCodePromptParser.terminalCommand(folder: "/tmp/test1", executable: "/opt/homebrew/bin/opencode")
        require(command == "cd -- '/tmp/test1' && exec '/opt/homebrew/bin/opencode'",
                "The Terminal command cds into the resolved folder and launches opencode")
        require(!command.contains("fix tests"), "The spoken prompt is not interpolated into the shell command")

        let script = OpenCodePromptParser.terminalAppleScript(command: command)
        require(script.contains("do script \"cd -- '/tmp/test1' && exec '/opt/homebrew/bin/opencode'\""),
                "AppleScript receives a quoted Terminal command")
        require(OpenCodePromptParser.isSafePath("/Users/tester/Desktop/test1"), "Absolute folders are accepted")
        require(!OpenCodePromptParser.isSafePath("relative"), "Relative launcher paths are rejected")
        require(!OpenCodePromptParser.isSafePath("/tmp/evil\nreboot"), "Paths with newlines are rejected")
    }
}
