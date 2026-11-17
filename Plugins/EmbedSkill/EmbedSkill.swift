import Foundation
import PackagePlugin

/// Compiles `skills/prove-it/SKILL.md` into the target as the `skillMarkdown`
/// constant, so `prove-it skill` works without any files next to the binary.
@main
struct EmbedSkill: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target _: Target) throws -> [Command] {
        let input = context.package.directoryURL.appending(path: "skills/prove-it/SKILL.md")
        let output = context.pluginWorkDirectoryURL.appending(path: "SkillMarkdown.swift")
        return [
            .buildCommand(
                displayName: "Embedding \(input.lastPathComponent)",
                executable: try context.tool(named: "EmbedText").url,
                arguments: [input.path, output.path, "skillMarkdown"],
                inputFiles: [input],
                outputFiles: [output]
            ),
        ]
    }
}
