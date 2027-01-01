import Observation

/// The one new agent key on the agent access screen: created only after the device owner confirms, shown once, and
/// forgotten when the session ends or when its agent is really disconnected. The key is stored nowhere, so what this
/// forgets cannot be shown again.
@MainActor
@Observable
final class ShownAgentKey {
    struct Value: Equatable {
        let agentName: String
        let key: AgentKey
        fileprivate let agentID: ConnectedAgent.ID
    }

    /// Nil when no key is shown.
    private(set) var value: Value?

    @ObservationIgnored private let access: AgentAccessService

    init(access: AgentAccessService) {
        self.access = access
    }

    /// Shows a key for the agent named `typedName`, then loads the list that now has it. A refused confirmation or a
    /// failed creation changes nothing here.
    func create(typedName: String, confirm: @MainActor () async -> Bool) async {
        let name = ConnectedAgent.name(typed: typedName)
        guard await confirm(), let created = await access.createAgentKey(named: name) else { return }
        value = Value(agentName: name, key: created.key, agentID: created.agentID)
        await access.loadAgents()
    }

    /// Forgets the key only when its own agent is gone; a disconnection that failed leaves the agent in the list.
    func disconnect(_ agent: ConnectedAgent) async {
        await access.disconnect(agent)
        if agent.id == value?.agentID, access.agents?.contains(where: { $0.id == agent.id }) != true {
            value = nil
        }
    }

    /// Call whenever the service signs in or out. Turning access off keeps the key.
    func sessionChanged() {
        if !access.status.isSignedIn { value = nil }
    }
}
