import Foundation
import NuiCore
import Observation

@MainActor
@Observable
final class BackendAdminModel {
    let capabilities: AdministrationCapabilities

    private let openWebUI: OpenWebUIClient?
    private let ollama: OllamaClient?
    private let hermes: HermesResponsesClient?
    private let gateway: HermesGatewayClient?

    private(set) var tools: [OpenWebUITool] = []
    private(set) var runningModels: [OllamaModelInfo] = []
    private(set) var jobs: [HermesJob] = []
    private(set) var skills: [JSONValue] = []
    private(set) var toolsets: [JSONValue] = []
    private(set) var mcpServers: [JSONValue] = []
    private(set) var bots: [HermesGatewayBot] = []
    private(set) var isLoading = false
    private(set) var isPulling = false
    private(set) var pullStatus: OllamaPullProgress?
    private(set) var errorMessage: String?

    init(
        openWebUI: OpenWebUIClient?,
        ollama: OllamaClient?,
        hermes: HermesResponsesClient?,
        gateway: HermesGatewayClient?,
        capabilities: AdministrationCapabilities
    ) {
        self.openWebUI = openWebUI
        self.ollama = ollama
        self.hermes = hermes
        self.gateway = gateway
        self.capabilities = capabilities
    }

    var hasContent: Bool {
        capabilities.tools || capabilities.ollamaModels || capabilities.jobs
            || capabilities.skills || capabilities.toolsets || capabilities.bots
    }

    func loadBots() async {
        guard let gateway else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            bots = try await gateway.listBots()
        } catch {
            errorMessage = (error as? NuiError)?.userMessage
                ?? "Bots could not be loaded."
        }
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        if capabilities.tools, let openWebUI {
            do {
                tools = try await openWebUI.listTools()
            } catch {
                errorMessage = message(error, fallback: "Tools could not be loaded.")
            }
        }
        if capabilities.ollamaModels, let ollama {
            do {
                runningModels = try await ollama.listRunningModels()
            } catch {
                errorMessage = message(error, fallback: "Running models could not be loaded.")
            }
        }
        if capabilities.jobs {
            do {
                if let hermes {
                    jobs = try await hermes.listJobs()
                } else if let gateway {
                    jobs = try await gateway.listJobs()
                }
            } catch {
                errorMessage = message(error, fallback: "Jobs could not be loaded.")
            }
        }
        if capabilities.skills {
            if let hermes {
                skills = (try? await hermes.listSkills()) ?? []
            } else if let gateway {
                if let result = try? await gateway.listSkills() {
                    skills = result.arrayValue
                        ?? result["skills"]?.arrayValue
                        ?? []
                }
            }
        }
        if capabilities.toolsets {
            if let hermes {
                toolsets = (try? await hermes.listToolsets()) ?? []
            } else if let gateway {
                if let result = try? await gateway.listTools() {
                    toolsets = result.arrayValue
                        ?? result["tools"]?.arrayValue
                        ?? []
                }
            }
        }
        if capabilities.mcpServers, let gateway {
            if let result = try? await gateway.listMCP() {
                mcpServers = result["servers"]?.arrayValue
                    ?? result["data"]?.arrayValue
                    ?? result.arrayValue
                    ?? []
            }
        }
    }

    func removeHostedOAuth(serverID: String) async {
        guard let openWebUI else { return }
        do {
            try await openWebUI.removeHostedMCPOAuth(serverID: serverID)
            tools = try await openWebUI.listTools()
        } catch {
            errorMessage = message(error, fallback: "The MCP grant could not be removed.")
        }
    }

    func deleteModel(_ model: OllamaModelInfo) async {
        guard let ollama else { return }
        do {
            try await ollama.deleteModel(model.id)
            runningModels.removeAll { $0.id == model.id }
        } catch {
            errorMessage = message(error, fallback: "The model could not be deleted.")
        }
    }

    func pullModel(_ name: String) async {
        guard let ollama else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isPulling = true
        errorMessage = nil
        defer { isPulling = false }
        do {
            for try await progress in ollama.pullModel(trimmed) {
                pullStatus = progress
            }
            pullStatus = nil
            runningModels = try await ollama.listRunningModels()
        } catch {
            errorMessage = message(error, fallback: "The model could not be pulled.")
        }
    }

    func createJob(name: String, prompt: String, schedule: String) async -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let schedule = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !prompt.isEmpty, !schedule.isEmpty else {
            errorMessage = "Enter a job name, prompt, and schedule."
            return false
        }
        do {
            let job: HermesJob
            if let hermes {
                job = try await hermes.createJob(
                    name: name,
                    prompt: prompt,
                    schedule: schedule
                )
            } else if let gateway {
                job = try await gateway.createJob(
                    name: name,
                    prompt: prompt,
                    schedule: schedule
                )
            } else {
                return false
            }
            jobs.insert(job, at: 0)
            return true
        } catch {
            errorMessage = message(error, fallback: "The job could not be created.")
            return false
        }
    }

    func jobAction(_ job: HermesJob, action: String) async {
        do {
            if let hermes {
                try await hermes.jobAction(id: job.id, action: action)
                jobs = try await hermes.listJobs()
            } else if let gateway {
                try await gateway.jobAction(id: job.id, action: action)
                jobs = try await gateway.listJobs()
            }
        } catch {
            errorMessage = message(error, fallback: "The job action failed.")
        }
    }

    func deleteJob(_ job: HermesJob) async {
        do {
            if let hermes {
                try await hermes.deleteJob(id: job.id)
            } else if let gateway {
                try await gateway.deleteJob(id: job.id)
            }
            jobs.removeAll { $0.id == job.id }
        } catch {
            errorMessage = message(error, fallback: "The job could not be deleted.")
        }
    }

    func displayName(_ value: JSONValue) -> String {
        value["name"]?.stringValue
            ?? value["id"]?.stringValue
            ?? value["command"]?.stringValue
            ?? "Item"
    }

    private func message(_ error: Error, fallback: String) -> String {
        (error as? NuiError)?.userMessage ?? fallback
    }
}
