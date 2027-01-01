import Foundation

/// What agents are told about handing over a before and after. The form is in a file next to the proofs, so an
/// update of PRBar can improve it, and agents only read it when they need it.
enum ProofGuide {
    static func text(folder: String) -> String { """
        # Showing the user a before and after

        PRBar shows this to the user, next to the question whether your work can be merged. They haven't seen the code, and look for a few seconds. PRBar writes this file; changes to it are lost.

        ## When

        Before you ask the user to approve a commit, a pull request or a merge, and before you say that a pull request is ready. Make one for each pull request.

        ## How to make it

        - "Before" comes from the code without your change, "after" from the code with it. Use the same steps, data, screen and size for both. Don't reuse an old picture.
        - **Something you can see:** a picture of each, both cropped the same way to the part that changed, at most 1.6 times as tall as wide, so it can be read at 200 points wide. Never a whole phone screen. For work behind the scenes, find the screen where the effect shows.
        - **Something you measure:** one number each, with its unit in the caption, and what it's out of ("wrong swaps of 1,200").
        - **An AI's answers:** the same question and the answer of each version, shortened with … to what matters. Ask at least \(Proof.Tally.enough.asked) questions, each \(Proof.Tally.enough.times) times, in both versions. Include some that the old version already got right, and count in `questions` how many got better, stayed the same or got worse.
        - **Nothing a user would notice** (a security update, a clean-up): say why in `nothingToCompare`, and leave out before and after.
        - Be honest. If the test shares a rule with the fix, or the example is the best of several, say so in `caution`; separate several with a semicolon, and don't repeat the numbers of `questions`. Leave out other people's private data.

        ## Handing it over

        Make a folder `"\(folder)/$T3CODE_THREAD_ID/<short-name>/"` (your thread's id in T3 Code; take the id from T3 Code's tools if the variable is empty). Put the pictures in it, and write `proof.json` last:

        ```json
        {
          "change": "One plain sentence for the user: what gets better. No code words.",
          "pr": "owner/repo#123, or leave it out while there is none",
          "folder": "/absolute/path/of/your/checkout",
          "base": "the branch it will be merged into",
          "commit": "the commit of the after, or leave it out if it isn't committed",
          "asked": "only for an AI's answers: the question",
          "before": { "image": "before.png", "caption": "1 of 5 searches finds something" },
          "after": { "image": "after.png", "caption": "4 of 5 find something" },
          "how": "same 5 searches and data, on an iPhone simulator",
          "caution": "what makes this weaker than it looks, if anything",
          "notTested": ["Android", "a slow network"],
          "questions": { "asked": 10, "times": 2, "better": 7, "same": 2, "worse": 1 },
          "more": [ { "before": { "number": "2 of 40" }, "after": { "number": "31 of 40", "caption": "searches that find something" } } ]
        }
        ```

        - A side has an `image`, a `text` or a `number` (at most 14 characters), and maybe a `caption`. `more` has further comparisons, for the large view.
        - Leave out what doesn't apply. `change` has at most 160 characters. Keep `how` and `caution` to a few words.
        - PRBar answers in `check.txt` in the same folder within some seconds. Fix what it says. If there's no answer, PRBar isn't running; go on.
        - When you change the code after this, look whether the after still holds, and write the files again. PRBar tells the user when the work changed since.
        - Never put these files or pictures in a repository. PRBar removes them \(Int(ProofStore.keptAfterwards / 86400)) days after the pull request is merged or closed.
        """ }

    static func request(for slot: ProofStore.Slot, folder: String) -> String {
        let what = slot.pr.map { "#\($0.number)" } ?? "this work"
        let first = slot.proof == nil ? "The user wants to see a before and after of \(what) in PRBar before deciding about it."
            : "The before and after of \(what) that PRBar shows was made before the latest changes. The user wants a new one."
        return """
            \(first) Please make it now, and hand it over the way \(folder)/README.md says. Read that file first. Your folder is "\(folder)/\(slot.thread)/<short-name>/".

            This doesn't approve anything: don't commit, open or merge anything because of it. When it's handed over, say so in a sentence, with whatever you still need the user to decide.
            """
    }
}
