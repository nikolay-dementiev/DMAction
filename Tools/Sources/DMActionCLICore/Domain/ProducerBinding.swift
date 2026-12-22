/// One `--producer <name>=<script>`.
public struct ProducerBinding: Equatable, Sendable {
    /// The name that an expression uses.
    public let name: String
    /// What the producer does on each call.
    public let script: Script

    /// Reads the argument of `--producer`, split at the first equals sign.
    public static func parse(_ argument: String) throws(UsageError) -> ProducerBinding {
        let shape = UsageError("--producer takes <name>=<script>")
        guard let equals = argument.firstIndex(of: "=") else { throw shape }
        let name = String(argument[..<equals])
        let scriptText = String(argument[argument.index(after: equals)...])
        guard !name.isEmpty, !scriptText.isEmpty else { throw shape }
        guard ProducerName.isValid(name) else {
            throw UsageError("'\(name)' is not a producer name")
        }
        return ProducerBinding(name: name, script: try Script.parse(scriptText, producer: name))
    }
}

/// The bindings of a call, checked against the names that its expression uses.
public struct ProducerBindings: Equatable, Sendable {
    private let scripts: [String: Script]

    /// Checks that every name is bound once and every binding is used.
    public init(bindings: [ProducerBinding], for parsed: ParsedExpression) throws(UsageError) {
        var scripts: [String: Script] = [:]
        for binding in bindings {
            guard scripts.updateValue(binding.script, forKey: binding.name) == nil else {
                throw UsageError("'\(binding.name)' is bound twice")
            }
        }
        for use in parsed.uses where scripts[use.name] == nil {
            throw UsageError("'\(use.name)' has no --producer binding", column: use.column)
        }
        let used = Set(parsed.uses.map(\.name))
        for binding in bindings where !used.contains(binding.name) {
            throw UsageError("--producer '\(binding.name)' is not used by the expression")
        }
        self.scripts = scripts
    }

    /// The script of `name`, or nil for a name that is not bound.
    public func script(for name: String) -> Script? {
        scripts[name]
    }
}

enum ProducerName {
    static func isValid(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, isLetter(first) || first == "_" else { return false }
        return name.unicodeScalars.allSatisfy { isLetter($0) || $0 == "_" || ("0"..."9").contains($0) }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
    }
}
