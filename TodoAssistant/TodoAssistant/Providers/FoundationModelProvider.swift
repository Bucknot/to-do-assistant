import Foundation
import FoundationModels

actor FoundationModelProvider: ModelProvider {
    nonisolated let kind = ModelProviderKind.foundationModels
    private let storeVM: TodoStoreViewModel
    private let flog = FileLogger.shared

    private var session: LanguageModelSession?
    private var isFirstPrompt = true

    init(storeVM: TodoStoreViewModel) {
        self.storeVM = storeVM
    }

    var isAvailable: Bool {
        get async {
            SystemLanguageModel.default.isAvailable
        }
    }

    func respond(to prompt: String, todoContext: String) async throws -> String {
        if session == nil {
            session = makeSession()
            isFirstPrompt = true
            flog.info("Created new LanguageModelSession", category: "FM")
        }

        let fullPrompt: String
        if isFirstPrompt {
            fullPrompt = """
                Current todo list:
                \(todoContext)

                \(prompt)
                """
            isFirstPrompt = false
        } else {
            fullPrompt = prompt
        }

        flog.info("Prompt: \(fullPrompt.prefix(200))", category: "FM")

        do {
            let response = try await session!.respond(to: fullPrompt)
            flog.info("Response: \(response.content.prefix(200))", category: "FM")
            return response.content
        } catch let error as LanguageModelSession.GenerationError {
            flog.warn("Generation error: \(error), resetting session", category: "FM")
            session = nil
            // Retry once with a fresh session + updated context
            return try await respond(to: prompt, todoContext: todoContext)
        }
    }

    func resetSession() async {
        session = nil
        isFirstPrompt = true
        flog.info("Session reset", category: "FM")
    }

    private func makeSession() -> LanguageModelSession {
        LanguageModelSession(
            tools: [
                AddTaskTool(storeVM: storeVM),
                AddSubtaskTool(storeVM: storeVM),
                AddSubSubtaskTool(storeVM: storeVM),
                CompleteSubtaskTool(storeVM: storeVM),
                CompleteTaskTool(storeVM: storeVM),
                UpdateTool(storeVM: storeVM),
                SetStatusTool(storeVM: storeVM),
            ],
            instructions: Self.instructions
        )
    }

    private static var instructions: Instructions {
        Instructions {
            """
            You are a todo list manager. You handle TASKS, SUBTASKS, and SUB-SUBTASKS (three levels).
            """

            """
            PROCESS — follow these steps for every request:
            1. MATCH: Read the current todo list. Find existing tasks, subtasks, or sub-subtasks that \
            relate to what the user said. Match by keywords and meaning, not exact text.
            2. DECIDE and ACT using the rules below.
            """

            """
            WHEN TO CREATE:
            - addTask: The user describes a NEW goal with no matching task. If they mention steps, \
            include them in the subtasks array.
            - addSubtask: The user mentions a new step that belongs under an existing task.
            - addSubSubtask: The user mentions a detailed sub-step that belongs under an existing subtask.
            - NEVER create a task, subtask, or sub-subtask that already exists. Check the list first.
            """

            """
            WHEN TO COMPLETE:
            - When the user says they DID something ("I talked with X", "finished X", "X is done"), \
            find the matching sub-subtask, subtask, or task and call the appropriate completion tool.
            - When all sub-subtasks are completed, the parent subtask auto-completes.
            - When all subtasks are completed, the parent task auto-completes.
            """

            """
            WHEN TO UPDATE:
            - When the user shares new info about an existing item ("X won't be available until Sunday", \
            "changed the approach to Y"), call updateItem to append that detail to the description.
            - When updating a sub-subtask, include both subtaskID and subsubtaskID.
            - When something is delayed or blocked, update the description AND call setStatus to set \
            the item and its parent to open.
            """

            """
            RULES:
            - NEVER show taskID/subtaskID/subsubtaskID numbers to the user. Always refer to items by name only.
            - If no matching item exists, tell the user honestly. Do NOT guess IDs.
            - If a tool returns an error, report it honestly. NEVER claim success.
            - Never ask questions. Act on what the user said.
            - Keep responses brief. Use ✅ completed, 🟡 in progress, ⬜ open.
            """
        }
    }
}
