import Foundation

/// What the file tools say about an app's root files. Nothing here applies to a store without them.
extension AgentTools {
    /// `spec` with the enabled root files mentioned, when it is one of AgentKit's own file tools. A spec the host worded
    /// itself is left alone, so this can't mention them twice.
    static func mentioning(_ rootFiles: [RootFile], in spec: ToolSpec) -> ToolSpec {
        guard let definition = definitions.first(where: { $0.name == spec.name }), spec == Self.spec(for: definition) else {
            return spec
        }
        return Self.spec(for: Self.mentioning(rootFiles, in: definition))
    }

    private static func mentioning(_ rootFiles: [RootFile], in definition: Definition) -> Definition {
        guard !rootFiles.isEmpty else { return definition }
        let all = list(rootFiles)
        let editable = list(rootFiles.filter(\.isAgentEditable))
        func describing(_ sentence: String, name: String? = nil) -> Definition {
            Definition(name: definition.name, description: definition.description + " " + sentence,
                       parameters: definition.parameters.map { parameter in
                           guard let name, parameter.name == "name" else { return parameter }
                           return Parameter(parameter.name, parameter.description + " " + name)
                       })
        }
        if definition.name == "list_files" {
            let managed = list(rootFiles.filter { !$0.isAgentEditable })
            return describing("Also lists whichever of these files at the project's root exist: \(all)."
                              + (managed.isEmpty ? "" : " The app manages \(managed): it can't be read or changed."))
        }
        guard !editable.isEmpty else { return definition }
        let exactName = "Or exactly one of these files at the project's root: \(editable)."
        return switch definition.name {
        case "read_file": describing("It also reads these files at the project's root: \(editable).", name: exactName)
        case "write_file": describing("It also writes these files at the project's root: \(editable).", name: exactName)
        case editFileName: describing("It also changes these files at the project's root: \(editable).", name: exactName)
        case "delete_file": describing("It also deletes these files at the project's root: \(editable).", name: exactName)
        case grepFilesName: describing("It also searches these files at the project's root: \(editable).")
        default: definition
        }
    }

    private static func list(_ files: [RootFile]) -> String { files.map(\.name).joined(separator: ", ") }
}

extension ToolValidator {
    /// The tools that take a root file's exact name as `name` (or, for `grep_files`, as `file`).
    static let rootFileToolNames: Set<String> = ["read_file", "write_file", AgentTools.editFileName, "delete_file",
                                                 AgentTools.grepFilesName]

    /// What a refused file name is told about the root files; empty when the app has none the agent may edit.
    static func rootFileHint(_ rootFiles: [RootFile]) -> String {
        let names = rootFiles.filter(\.isAgentEditable).map(\.name)
        return names.isEmpty ? "" : " The root files here are exactly: \(names.joined(separator: ", "))."
    }

    /// Whether `raw` is exactly a root file's name. Compared byte for byte, so no other spelling stands for it.
    static func isRootFileName(_ raw: String, of tool: String, in rootFiles: [RootFile]) -> Bool {
        rootFileToolNames.contains(tool) && rootFiles.contains { $0.name.utf8.elementsEqual(raw.utf8) }
    }
}
