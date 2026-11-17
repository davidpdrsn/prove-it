import ArgumentParser
import Foundation
import ProveItCore

@main
struct ProveIt: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "prove-it",
        abstract: "Send proof of your work, or suggestions to choose from, to the Prove It inbox for a human to review.",
        discussion: "Run `prove-it skill` for agent instructions.",
        version: "0.1.0",
        subcommands: [Send.self, Suggest.self, Wait.self, ListCommand.self, Skill.self]
    )
}

/// Exit code for `wait` and `--wait` when the timeout passes before the review is done.
let timeoutExitCode: Int32 = 3

struct Send: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Send proof for review. The reviewer approves, requests changes or rejects.",
        discussion: """
        Prints the review id. With --wait, prints the response JSON instead.
        """
    )

    @OptionGroup var options: ReviewOptions

    func run() throws {
        try options.submit(mode: .proof)
    }
}

struct Suggest: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Send suggestions. The reviewer chooses one or rejects them all.",
        discussion: """
        Each file and each --text is one suggestion. Send at least two.
        Prints the review id. With --wait, prints the response JSON instead.
        """
    )

    @OptionGroup var options: ReviewOptions

    func validate() throws {
        if options.files.count + options.text.count < 2 {
            throw ValidationError("Give at least two suggestions, as files or --text.")
        }
    }

    func run() throws {
        try options.submit(mode: .suggestions)
    }
}

/// Options shared by `send` and `suggest`.
struct ReviewOptions: ParsableArguments {
    @Argument(help: "Files to send. Use - to read text from stdin.")
    var files: [String] = []

    @Option(name: .shortAndLong, help: "Title shown in the inbox. Defaults to the first file name.")
    var title: String?

    @Option(name: .shortAndLong, help: "What the reviewer should look at.")
    var message: String?

    @Option(help: "Inline text. Repeat to add more items.")
    var text: [String] = []

    @Option(help: "Name of the sender. Defaults to $PROVE_IT_AGENT.")
    var agent: String?

    @Flag(help: "Wait for the review and print the response JSON.")
    var wait = false

    @Option(help: "Seconds to wait with --wait. Exits with code 3 on timeout.")
    var timeout: Double?

    @Flag(name: .customLong("no-open"), help: "Don't launch the app.")
    var noOpen = false

    func validate() throws {
        if files.isEmpty, text.isEmpty {
            throw ValidationError("Give at least one file, `-` for stdin, or --text.")
        }
        if timeout != nil, !wait {
            throw ValidationError("--timeout only applies with --wait.")
        }
    }

    func submit(mode: ReviewMode) throws {
        var sources: [Inbox.Source] = []
        for file in files {
            if file == "-" {
                let data = FileHandle.standardInput.readDataToEndOfFile()
                sources.append(.text(String(decoding: data, as: UTF8.self), name: "stdin.txt"))
            } else {
                sources.append(.file(URL(fileURLWithPath: file).standardizedFileURL))
            }
        }
        for (index, value) in text.enumerated() {
            sources.append(.text(value, name: text.count == 1 ? "text.txt" : "text-\(index + 1).txt"))
        }

        let environment = ProcessInfo.processInfo.environment
        let inbox = Inbox.default
        let request = try inbox.submit(
            mode: mode,
            title: title ?? defaultTitle,
            message: message,
            agent: agent ?? environment["PROVE_IT_AGENT"].flatMap { $0.isEmpty ? nil : $0 },
            cwd: FileManager.default.currentDirectoryPath,
            sources: sources
        )

        if !noOpen { openApp() }

        if wait {
            try waitAndPrint(inbox: inbox, id: request.id, timeout: timeout)
        } else {
            print(request.id)
        }
    }

    private var defaultTitle: String {
        if let file = files.first(where: { $0 != "-" }) {
            return URL(fileURLWithPath: file).lastPathComponent
        }
        return "Text for review"
    }
}

struct Wait: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Wait for a review and print the response JSON.",
        discussion: "Exits with code 3 if the timeout passes first. Run it again to keep waiting."
    )

    @Argument(help: "The review id printed by `send` or `suggest`.")
    var id: String

    @Option(help: "Seconds to wait. Waits forever when omitted.")
    var timeout: Double?

    func run() throws {
        try waitAndPrint(inbox: Inbox.default, id: id, timeout: timeout)
    }
}

struct ListCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List reviews. Shows pending ones unless --all is given."
    )

    @Flag(help: "Include reviews that already have a response.")
    var all = false

    func run() throws {
        let inbox = Inbox.default
        for request in inbox.loadRequests() {
            let status = inbox.loadResponse(id: request.id)?.status.rawValue
            if status != nil, !all { continue }
            print("\(request.id)\t\(request.mode.rawValue)\t\(status ?? "pending")\t\(request.title)")
        }
    }
}

struct Skill: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Print an agent skill (SKILL.md) that explains how to use this CLI.",
        discussion: """
        Install it in an agent's skills directory, for example:

          mkdir -p <skills-dir>/prove-it
          prove-it skill > <skills-dir>/prove-it/SKILL.md

        `just install` in the prove-it repo does this for ~/config/agents/skills.
        """
    )

    func run() {
        // Generated at build time from skills/prove-it/SKILL.md by the EmbedSkill plugin.
        print(skillMarkdown, terminator: "")
    }
}

private func waitAndPrint(inbox: Inbox, id: String, timeout: Double?) throws {
    guard let response = try inbox.waitForResponse(id: id, timeout: timeout) else {
        FileHandle.standardError.write(Data(
            "Timed out waiting for review \(id). It is still pending. Run `prove-it wait \(id)` to keep waiting.\n".utf8
        ))
        throw ExitCode(timeoutExitCode)
    }
    let data = try InboxJSON.encoder().encode(response)
    print(String(decoding: data, as: UTF8.self))
}

/// Launches the app in the background. The request stays queued if the app isn't installed.
private func openApp() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-g", "-b", Inbox.appBundleIdentifier]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus == 0 { return }
    } catch {}
    FileHandle.standardError.write(Data(
        "warning: couldn't open Prove It.app. The review is queued and shows up when the app starts.\n".utf8
    ))
}
