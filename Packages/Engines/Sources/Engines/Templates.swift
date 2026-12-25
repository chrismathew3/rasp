import PillCore

/// Ways to lay out meeting notes. The guidance is plain words, so anyone can change it.
public enum Templates {
    public static let builtIn = [
        Template(id: "general", name: "General", guidance: """
        Start with a heading "In short" and one to three bullets on what this meeting settled.
        Then one heading for each main topic, in the order they came up.
        End with "Next steps": what someone agreed to do, with who and by when if they said so.
        """),
        Template(id: "one-to-one", name: "One-to-one", guidance: """
        Use these headings: "How things are going", "What’s in the way", "Feedback", "Next steps".
        Keep feedback close to the words that were used, and make clear who gave it.
        Leave small talk out, but keep anything personal they asked the other to remember.
        """),
        Template(id: "customer-call", name: "Customer call", guidance: """
        Use these headings: "Who they are", "What they need", "What they use today", "Worries and objections", "Price and timing", "Next steps".
        Prefer the customer’s own words for needs and worries, in quotation marks when they are exact.
        Don’t say they are interested or ready to buy unless they said it.
        """),
        Template(id: "interview", name: "Interview", guidance: """
        Use these headings: "Background", "What they’ve done", "How they think", "What they asked", "Next steps".
        Write down what the candidate said, with concrete examples. Don’t score or judge them, and don’t mention age, family, health or anything else that shouldn’t affect the job.
        """),
        Template(id: "stand-up", name: "Stand-up", guidance: """
        Use one heading for each person who spoke, named the way the transcript names them. Under each, say what they finished, what’s next and what’s blocking them.
        End with "Blocked" if anything needs someone else’s help. Keep every bullet under fifteen words.
        """),
        Template(id: "brainstorm", name: "Brainstorm", guidance: """
        Start with "The question": what they were trying to work out.
        Then "Ideas": every idea, grouped with similar ones, including the odd ones. Say what people liked or doubted about each.
        End with "Worth trying": only what they said they would take further.
        """),
    ]
}
