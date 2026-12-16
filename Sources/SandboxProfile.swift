import Foundation

// =============================================================================
//  SandboxProfile.swift
//  ---------------------------------------------------------------------------
//  Turns granted capabilities into a macOS sandbox (Seatbelt) profile. Every
//  process CLU runs starts under /usr/bin/sandbox-exec with this profile, and
//  the kernel applies it to everything that process starts as well: scripts
//  calling scripts, subshells, interpreters. A process inside the sandbox can
//  add a stricter sandbox of its own but can never loosen this one.
//
//  Shape of the profile (later rules win in Seatbelt):
//    • deny everything by default
//    • allow running programs, and reading the system files they need
//    • deny reading home folders, external volumes and other temp files,
//      then re-allow exactly the granted folders
//    • allow writing only to granted folders and the action's own temp folder
//    • deny protected places (keys, mail, CLU's own data and log) last, so no
//      grant can reach them
//    • network: only CLU's local proxy, which passes granted hosts only
//    • Apple Events: only to granted apps; opening apps is never allowed
//
//  The list of system services and devices is informed by the profiles of
//  Chromium and Anthropic's open-source sandbox-runtime.
// =============================================================================

enum SandboxProfile {

    /// Folders that are unreadable unless a capability grants them.
    static var privateRoots: [String] {
        Array(Set([CapabilityPath.home, "/Users", "/Volumes", "/private/var/folders", "/private/tmp"])).sorted()
    }

    static func make(capabilities: Set<Capability>,
                     temporaryDirectory: String,
                     proxyPort: UInt16?) -> String {
        var readFolders = Set<String>()
        var writeFolders = Set<String>([temporaryDirectory])
        var apps = Set<String>()
        for capability in capabilities {
            switch capability {
            case .filesystem(let path, .read):
                readFolders.insert(path)
            case .filesystem(let path, .readWrite), .shell(let path):
                readFolders.insert(path)
                writeFolders.insert(path)
            case .appleScript(let app):
                if let id = app.bundleID { apps.insert(id) }
            case .network:
                break
            }
        }
        readFolders.formUnion(writeFolders)

        var p: [String] = [
            "(version 1)",
            "(deny default)",
            "",
            "; Running programs",
            "(allow process-fork)",
            "(allow process-exec)",
            "(allow process-info* (target same-sandbox))",
            "(allow signal (target same-sandbox))",
            "(allow mach-priv-task-port (target same-sandbox))",
            "(allow sysctl-read)",
            "(allow user-preference-read)",
            "(allow ipc-posix-shm)",
            "(allow ipc-posix-sem)",
            "(allow pseudo-tty)",
            "(allow iokit-get-properties)",
            "(allow iokit-open (iokit-registry-entry-class \"RootDomainUserClient\"))",
            "(allow system-socket (require-all (socket-domain AF_SYSTEM) (socket-protocol 2)))",
            "(allow distributed-notification-post)",
            "(allow mach-lookup",
            "  (global-name \"com.apple.system.opendirectoryd.libinfo\")",
            "  (global-name \"com.apple.system.opendirectoryd.membership\")",
            "  (global-name \"com.apple.system.notification_center\")",
            "  (global-name \"com.apple.system.logger\")",
            "  (global-name \"com.apple.logd\")",
            "  (global-name \"com.apple.bsd.dirhelper\")",
            "  (global-name \"com.apple.PowerManagement.control\")",
            "  (global-name \"com.apple.FontObjectsServer\")",
            "  (global-name \"com.apple.fonts\")",
            "  (global-name \"com.apple.lsd.mapdb\")",
            "  (global-name \"com.apple.coreservices.launchservicesd\")",
            "  (global-name \"com.apple.distributed_notifications@Uv3\"))",
            "",
            "; Reading: system files yes, home folders and other temp files no",
            "(allow file-read-metadata)",
            "(allow file-read* file-map-executable)",
            "(deny file-read* file-map-executable \(filters(privateRoots)))",
        ]
        if !readFolders.isEmpty {
            p.append("(allow file-read* file-map-executable \(filters(readFolders.sorted())))")
        }
        p += [
            "",
            "; Writing: granted folders and this action's temp folder only",
            "(allow file-write* \(filters(writeFolders.sorted())))",
            "(allow file-read-data file-write-data file-ioctl",
            "  (literal \"/dev/null\") (literal \"/dev/zero\") (literal \"/dev/tty\")",
            "  (literal \"/dev/random\") (literal \"/dev/urandom\") (literal \"/dev/dtracehelper\"))",
            "",
            "; Protected places, whatever was granted",
            "(deny file-read* file-write* file-map-executable \(filters(CapabilityPath.protectedReadWrite)))",
            "(deny file-write* \(filters(CapabilityPath.protectedWrite)))",
            "",
            "; Network",
        ]
        if let proxyPort {
            p += [
                "(allow network-outbound (remote ip \"localhost:\(proxyPort)\"))",
                "(allow mach-lookup (global-name \"com.apple.trustd.agent\") (global-name \"com.apple.SecurityServer\"))",
            ]
        } else {
            p.append("; none granted")
        }
        p += ["", "; Apple Events"]
        if apps.isEmpty {
            p.append("; none granted")
        } else {
            p.append("(allow mach-lookup (global-name \"com.apple.coreservices.appleevents\"))")
            p.append("(allow appleevent-send \(apps.sorted().map { "(appleevent-destination \(quote($0)))" }.joined(separator: " ")))")
        }
        return p.joined(separator: "\n") + "\n"
    }

    /// `(subpath "…") (subpath "…")`
    static func filters(_ paths: [String]) -> String {
        paths.map { "(subpath \(quote($0)))" }.joined(separator: " ")
    }

    /// A Seatbelt string literal. Backslashes and quotes are escaped so a
    /// folder name can't end the string and add rules of its own.
    static func quote(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }
}
