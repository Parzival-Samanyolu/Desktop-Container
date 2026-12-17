import Foundation

/// Everything the Run Container sheet collects, turned into `container run` arguments.
public struct RunConfiguration: Hashable, Sendable {
    public struct Port: Hashable, Sendable, Identifiable {
        public var id = UUID()
        public var hostPort: String
        public var containerPort: String
        public var proto: String

        public init(hostPort: String = "", containerPort: String = "", proto: String = "tcp") {
            self.hostPort = hostPort
            self.containerPort = containerPort
            self.proto = proto
        }
    }

    public struct Mount: Hashable, Sendable, Identifiable {
        public var id = UUID()
        /// A volume name or an absolute host path.
        public var source: String
        public var destination: String
        public var readOnly: Bool

        public init(source: String = "", destination: String = "", readOnly: Bool = false) {
            self.source = source
            self.destination = destination
            self.readOnly = readOnly
        }
    }

    public struct Variable: Hashable, Sendable, Identifiable {
        public var id = UUID()
        public var key: String
        public var value: String

        public init(key: String = "", value: String = "") {
            self.key = key
            self.value = value
        }
    }

    public var image: String
    public var name: String = ""
    /// The command and its arguments, as typed. Split shell-style.
    public var command: String = ""
    public var entrypoint: String = ""
    public var workingDirectory: String = ""
    public var ports: [Port] = []
    public var mounts: [Mount] = []
    public var environment: [Variable] = []
    public var labels: [Variable] = []
    /// 0 means the CLI default.
    public var cpus: Int = 0
    /// For example `2G`. Empty means the CLI default.
    public var memory: String = ""
    public var network: String = ""
    public var removeWhenStopped: Bool = false
    public var rosetta: Bool = false

    public init(image: String) {
        self.image = image
    }

    public func arguments() -> [String] {
        var arguments = ["run", "--detach"]
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if !trimmedName.isEmpty { arguments += ["--name", trimmedName] }
        if removeWhenStopped { arguments.append("--rm") }
        if rosetta { arguments.append("--rosetta") }
        if cpus > 0 { arguments += ["--cpus", String(cpus)] }
        let trimmedMemory = memory.trimmingCharacters(in: .whitespaces)
        if !trimmedMemory.isEmpty { arguments += ["--memory", trimmedMemory] }
        if !network.isEmpty { arguments += ["--network", network] }
        let trimmedWorkdir = workingDirectory.trimmingCharacters(in: .whitespaces)
        if !trimmedWorkdir.isEmpty { arguments += ["--workdir", trimmedWorkdir] }
        let trimmedEntrypoint = entrypoint.trimmingCharacters(in: .whitespaces)
        if !trimmedEntrypoint.isEmpty { arguments += ["--entrypoint", trimmedEntrypoint] }

        for port in ports {
            let host = port.hostPort.trimmingCharacters(in: .whitespaces)
            let container = port.containerPort.trimmingCharacters(in: .whitespaces)
            guard !container.isEmpty else { continue }
            let proto = port.proto.lowercased() == "udp" ? "/udp" : ""
            arguments += ["--publish", "\(host.isEmpty ? container : host):\(container)\(proto)"]
        }
        for mount in mounts {
            let source = mount.source.trimmingCharacters(in: .whitespaces)
            let destination = mount.destination.trimmingCharacters(in: .whitespaces)
            guard !source.isEmpty, !destination.isEmpty else { continue }
            arguments += ["--volume", "\(source):\(destination)\(mount.readOnly ? ":ro" : "")"]
        }
        for variable in environment {
            let key = variable.key.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            arguments += ["--env", "\(key)=\(variable.value)"]
        }
        for label in labels {
            let key = label.key.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            arguments += ["--label", "\(key)=\(label.value)"]
        }

        arguments.append(image.trimmingCharacters(in: .whitespaces))
        arguments += Self.splitCommandLine(command)
        return arguments
    }

    /// Splits a command line like a POSIX shell would for words and quotes (no expansion).
    public static func splitCommandLine(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var inWord = false
        var quote: Character?
        var escaping = false
        for character in line {
            if escaping {
                current.append(character)
                escaping = false
                continue
            }
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else if character == "\\" && activeQuote == "\"" {
                    escaping = true
                } else {
                    current.append(character)
                }
                continue
            }
            switch character {
            case "\\":
                escaping = true
                inWord = true
            case "\"", "'":
                quote = character
                inWord = true
            case " ", "\t", "\n":
                if inWord {
                    words.append(current)
                    current = ""
                    inWord = false
                }
            default:
                current.append(character)
                inWord = true
            }
        }
        if inWord { words.append(current) }
        return words
    }
}
