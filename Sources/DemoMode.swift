import Foundation

// =============================================================================
//  DemoMode.swift
//  ---------------------------------------------------------------------------
//  Launch with `--demo` (see demo-mode.command) to run C.L.U. against a
//  separate set of sample chats and an empty sample memory file, for
//  screenshots and presentations. Your real chats and memory are never read
//  or written in demo mode.
// =============================================================================

enum DemoMode {
    static let isOn = ProcessInfo.processInfo.arguments.contains("--demo")

    /// Sample chats shown the first time demo mode runs.
    static func sampleSessions(now: Date = Date()) -> [SavedSession] {
        let day: TimeInterval = 86_400

        func chat(_ title: String, ago: TimeInterval, pinned: Bool = false,
                  _ turns: [(String, String)]) -> SavedSession {
            let start = now.addingTimeInterval(-ago)
            var messages: [[String: String]] = []
            for (i, turn) in turns.enumerated() {
                let ts = start.addingTimeInterval(Double(i) * 40)
                messages.append(["role": turn.0, "content": turn.1, "bookmarked": "0",
                                 "ts": String(ts.timeIntervalSince1970)])
            }
            return SavedSession(id: UUID().uuidString, title: title, messages: messages,
                                date: start.timeIntervalSince1970, isPinned: pinned)
        }

        return [
            chat("Rename photos by date", ago: 600, [
                ("user", "Rename every photo in ~/Pictures/Trip so the name starts with the date it was taken."),
                ("assistant", """
                Here's a safe way to do it. It reads each photo's capture date with `mdls`, then renames it to `YYYY-MM-DD_original-name.jpg`. Files that already start with a date are skipped.

                ```bash
                cd ~/Pictures/Trip
                for f in *.jpg *.jpeg *.heic; do
                  [ -e "$f" ] || continue
                  case "$f" in [0-9][0-9][0-9][0-9]-*) continue ;; esac
                  d=$(mdls -raw -name kMDItemContentCreationDate "$f" | cut -c1-10)
                  [ "$d" != "(null)" ] && mv -n "$f" "${d}_$f"
                done
                ls | head
                ```

                Press **Run** and I'll check the result. `mv -n` never overwrites an existing file, so nothing can be lost.
                """)
            ]),
            chat("Explain Swift actors", ago: 3 * 3600, pinned: true, [
                ("user", "Explain Swift actors like I already know classes."),
                ("assistant", """
                An **actor** is a reference type, like a class, that protects its own state from data races.

                - Only one task runs code *inside* an actor at a time.
                - From outside, you call its methods with `await`, because you might have to wait your turn.
                - Inside, you use its properties normally.

                ```swift
                actor Counter {
                    private var value = 0
                    func increment() -> Int {
                        value += 1
                        return value
                    }
                }

                let counter = Counter()
                let n = await counter.increment()
                ```

                Use a class when you need shared mutable state with your own locking, and an actor when you want the compiler to enforce safety for you.
                """)
            ]),
            chat("Plan a weekend in Lisbon", ago: 2 * day, [
                ("user", "Two days in Lisbon in spring, not too touristy."),
                ("assistant", "**Day 1:** Alfama in the morning before the crowds, lunch at a tasca, then the LX Factory and sunset at Miradouro de Santa Catarina.\n\n**Day 2:** Train to Cascais, walk the coast to Boca do Inferno, back for dinner in Campo de Ourique.")
            ]),
            chat("Summarise meeting notes", ago: 4 * day, [
                ("user", "Summarise these notes into decisions and actions."),
                ("assistant", "**Decisions**\n- Ship the beta on the 14th.\n- Drop the export feature from v1.\n\n**Actions**\n- Sam: finish onboarding copy by Friday.\n- Priya: run the security review.")
            ]),
            chat("Compare TCP and UDP", ago: 9 * day, [
                ("user", "TCP vs UDP in one table."),
                ("assistant", "| | TCP | UDP |\n|---|---|---|\n| Connection | Yes | No |\n| Ordering | Guaranteed | None |\n| Speed | Slower | Faster |\n| Use for | Web, email | Games, calls |")
            ]),
            chat("Check free disk space", ago: 12 * day, [
                ("user", "How much space is left on my Mac?"),
                ("assistant", "Run this and I'll read the result:\n\n```bash\ndf -h /\n```")
            ]),
            chat("Fix a Python import error", ago: 20 * day, [
                ("user", "ModuleNotFoundError: No module named 'requests'"),
                ("assistant", "The package isn't installed for the Python you're running. Install it for that exact interpreter:\n\n```bash\npython3 -m pip install requests\n```")
            ]),
            chat("Draft a polite follow-up email", ago: 34 * day, [
                ("user", "Follow up on an application I sent two weeks ago."),
                ("assistant", "Subject: Following up on my application\n\nHi Jordan,\n\nI hope you're well. I applied for the Junior Analyst role on 2 March and wanted to check whether there's any update. I'm still very interested and happy to share anything else you need.\n\nBest regards,\nAlex")
            ])
        ]
    }

    /// Sample memory file contents for demo mode.
    static let sampleMemory = """
    # C.L.U. Memory
    Separate entries with ---

    ---

    Prefers short, direct answers.

    ---

    Working on a SwiftUI app and learning about networking.
    """
}
