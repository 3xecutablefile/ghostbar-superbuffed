import Foundation

@main
struct OrbHUDCheck {
    static func require(_ value: Bool, _ message: String) {
        guard value else { fatalError(message) }
    }

    static func main() {
        checkOrbStateMachine()
        checkSilenceEndpoint()
        checkWakeWordMatching()
        checkOpenCodeParsing()
        checkEscaping()
        print("Orb HUD, wake word, and OpenCode prompt checks passed")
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

    static func checkSilenceEndpoint() {
        var endpointer = SilenceEndpointer()
        require(!endpointer.observe(level: 0.01, at: 1.0), "Silence before speech does not end the capture")
        require(!endpointer.observe(level: 0.4, at: 1.2), "Speech keeps the capture open")
        require(!endpointer.observe(level: 0.02, at: 2.0), "Short silence after speech keeps listening")
        require(endpointer.observe(level: 0.01, at: 2.51), "About 1.3 seconds of silence ends the command")
        require(SilenceEndpointer().silenceSeconds == 1.3, "Wake-word command capture uses 1.3s silence endpointing")
    }

    static func checkWakeWordMatching() {
        let heyUltron = WakeWordMatcher.match("Hey Ultron, open Spotify")
        require(heyUltron?.command == "open Spotify", "Hey Ultron, open Spotify extracts the command")

        let ultron = WakeWordMatcher.match("Ultron prompt opencode to fix tests")
        require(ultron?.command == "prompt opencode to fix tests",
                "Ultron prompt opencode to fix tests extracts the command")

        let mixed = WakeWordMatcher.match("hey ghost, Open Spotify!")
        require(mixed?.command.lowercased() == "open spotify", "Wake matching is case-insensitive and punctuation-safe")

        let configured = WakeWordMatcher.match("Computer, what's the weather?", configuredPhrase: "Computer")
        require(configured?.command.lowercased() == "what's the weather", "A custom wake phrase extracts the remainder")

        require(WakeWordMatcher.match("open Spotify") == nil, "Speech without a wake word is ignored")
        require(WakeWordMatcher.match("Hey Ghost")?.command.isEmpty == true, "A bare wake word arms command capture")
        require(WakeWordMatcher.containsWakeWord("please Hey Ghost open chat"),
                "Wake detection finds the phrase inside a partial transcript")
        require(GhostbarVoiceSettings.defaults.wakeWordPhrase == "Hey Ghost", "The default wake phrase is Hey Ghost")
        require(!GhostbarVoiceSettings.defaults.wakeWordEnabled, "Hands-free wake word stays opt-in")
        require(GhostbarVoiceSettings.defaults.voiceTalkBackEnabled, "Voice talk-back is enabled by default")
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
