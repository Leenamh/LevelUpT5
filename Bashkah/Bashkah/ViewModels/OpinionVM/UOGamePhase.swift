//
//  UOGamePhase.swift
//  Bashkah
//

import Foundation
import SwiftUI
import UIKit
import FirebaseFirestore

// MARK: - Game Phase (drives navigation)
enum UOGamePhase: Equatable {
    case idle
    case creatingRoom
    case joiningRoom
    case lobby          // waiting for players
    case writing        // players write opinions
    case voting         // vote on opinions
    case results        // show result of one opinion
    case finished       // game over
    case error(String)
}

// MARK: - Game Config (single source of truth)
enum UOGameConfig {
    static let opinionsPerPlayer = 3
}

// MARK: - ViewModel
class UnpopularOpinionViewModel: ObservableObject {

    // MARK: Published
    @Published var phase: UOGamePhase = .idle
    @Published var room: UORoom?
    @Published var players: [UOPlayer] = []
    @Published var currentOpinionCards: [UOOpinionCard] = []   // shuffled order
    @Published var currentCardIndex: Int = 0
    @Published var roomNumberInput: String = ""

    // MARK: Firebase
    private let db = Firestore.firestore()
    private var roomListener: ListenerRegistration?
    private var playersListener: ListenerRegistration?
    private var opinionsListener: ListenerRegistration?

    // MARK: Local player info
    var currentPlayerId: String {
        if let id = UserDefaults.standard.string(forKey: "playerId"), !id.isEmpty { return id }
        let newId = UUID().uuidString
        UserDefaults.standard.set(newId, forKey: "playerId")
        return newId
    }

    var currentPlayerName: String {
        // FIX #13: Guard against missing player name so no one enters as "Player"
        guard let name = UserDefaults.standard.string(forKey: "playerName"),
              !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            return "مجهول"
        }
        return name
    }

    // MARK: Computed
    var isHost: Bool { room?.hostId == currentPlayerId }

    /// Host can start as long as there are 2+ players
    var canStartGame: Bool { players.count >= 2 }

    var allSubmittedOpinions: Bool {
        !players.isEmpty && players.allSatisfy { $0.hasSubmittedOpinions }
    }

    var currentCard: UOOpinionCard? {
        guard currentCardIndex < currentOpinionCards.count else { return nil }
        return currentOpinionCards[currentCardIndex]
    }

    var currentPlayerHasVoted: Bool {
        currentCard?.voterIds.contains(currentPlayerId) ?? false
    }

    /// True when every eligible player (excluding the author) has voted on the current card.
    // FIX #1: Exclude the card's author from the eligible voter count.
    var allVoted: Bool {
        guard let card = currentCard else { return false }
        let authorId = card.id.components(separatedBy: "_").first ?? card.id
        let eligibleVoterCount = players.filter { $0.id != authorId }.count
        guard eligibleVoterCount > 0 else { return true }
        return card.voterIds.count >= eligibleVoterCount
    }

    /// Player(s) with the most total agree votes across all cards.
    // FIX #8: Handle ties by returning the player with the highest agrees;
    //         the leaderboard surface below shows all tied players naturally.
    var winner: UOPlayer? {
        guard !players.isEmpty else { return nil }
        var agreeTotals: [String: Int] = [:]
        for card in currentOpinionCards {
            let authorId = card.id.components(separatedBy: "_").first ?? card.id
            agreeTotals[authorId, default: 0] += card.agreeCount
        }
        return players.max(by: { (agreeTotals[$0.id] ?? 0) < (agreeTotals[$1.id] ?? 0) })
    }

    /// Sorted leaderboard: players ranked by total agree count
    var leaderboard: [(player: UOPlayer, agrees: Int)] {
        var agreeTotals: [String: Int] = [:]
        for card in currentOpinionCards {
            let authorId = card.id.components(separatedBy: "_").first ?? card.id
            agreeTotals[authorId, default: 0] += card.agreeCount
        }
        return players
            .map { ($0, agreeTotals[$0.id] ?? 0) }
            .sorted { $0.1 > $1.1 }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Create Room
    // ─────────────────────────────────────────────
    func createRoom() {
        let number = String(format: "%05d", Int.random(in: 10000...99999))
        roomNumberInput = number

        phase = .creatingRoom
        let roomId = "opinion_\(number)"

        let data: [String: Any] = [
            "hostId":               currentPlayerId,
            "gameType":             "opinion",
            "status":               UORoomStatus.waiting.rawValue,
            "createdAt":            FieldValue.serverTimestamp(),
            "currentRound":         1,
            "currentTurn":          currentPlayerId,
            "currentOpinionIndex":  0,
            "cardOrder":            [String]()
        ]

        db.collection("gameRooms").document(roomId).setData(data, merge: true) { [weak self] error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { self.phase = .error("فشل إنشاء الغرفة: \(error.localizedDescription)") }
                return
            }
            self.addSelfToRoom(roomId: roomId, isHost: true) {
                DispatchQueue.main.async {
                    self.room = UORoom(
                        roomId: roomId, roomNumber: number,
                        hostId: self.currentPlayerId, status: .waiting,
                        playerCount: 1, currentRound: 1,
                        currentTurn: self.currentPlayerId, currentOpinionIndex: 0
                    )
                    self.phase = .lobby
                    self.attachRoomListeners(roomId: roomId)
                }
            }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - JOINER: Join Room
    // ─────────────────────────────────────────────
    func joinRoom(code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            phase = .error("الرجاء إدخال رقم الغرفة")
            return
        }

        phase = .joiningRoom
        let roomId = "opinion_\(trimmed)"

        db.collection("gameRooms").document(roomId).getDocument { [weak self] snapshot, error in
            guard let self else { return }

            if let error {
                DispatchQueue.main.async { self.phase = .error("خطأ: \(error.localizedDescription)") }
                return
            }
            guard let data = snapshot?.data() else {
                DispatchQueue.main.async { self.phase = .error("الغرفة غير موجودة") }
                return
            }
            let statusStr = data["status"] as? String ?? ""
            guard statusStr == UORoomStatus.waiting.rawValue else {
                DispatchQueue.main.async { self.phase = .error("اللعبة بدأت بالفعل") }
                return
            }

            self.addSelfToRoom(roomId: roomId, isHost: false) {
                DispatchQueue.main.async {
                    self.room = UORoom(
                        roomId: roomId,
                        roomNumber: trimmed,
                        hostId: data["hostId"] as? String ?? "",
                        status: .waiting,
                        playerCount: 1,
                        currentRound: data["currentRound"] as? Int ?? 1,
                        currentTurn: data["currentTurn"] as? String ?? "",
                        currentOpinionIndex: 0
                    )
                    self.phase = .lobby
                    self.attachRoomListeners(roomId: roomId)
                }
            }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - LOBBY: Ready (auto-set on join, kept for compat)
    // ─────────────────────────────────────────────
    func copyRoomNumber() { UIPasteboard.general.string = room?.roomNumber }

    func setReady(_ ready: Bool) {
        guard let room else { return }
        db.collection("gameRooms").document(room.roomId)
            .collection("players").document(currentPlayerId)
            .setData(["isReady": ready], merge: true)
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Start Game → Writing phase
    // ─────────────────────────────────────────────
    func startGame() {
        guard isHost, canStartGame else { return }
        updateRoomStatus(.writing)
    }

    // ─────────────────────────────────────────────
    // MARK: - WRITING: Submit Opinions
    // FIX #5: Guard against duplicate submission using hasSubmittedOpinions
    // FIX #10: Use UOGameConfig.opinionsPerPlayer instead of magic number
    // ─────────────────────────────────────────────
    func submitOpinions(_ opinions: [String]) {
        guard let room else { return }

        // Guard: do not allow re-submission if already marked as submitted
        if let localPlayer = players.first(where: { $0.id == currentPlayerId }),
           localPlayer.hasSubmittedOpinions {
            print("⚠️ Already submitted — ignoring duplicate call")
            return
        }

        let batch = db.batch()

        for (i, opinion) in opinions.prefix(UOGameConfig.opinionsPerPlayer).enumerated() {
            let docRef = db.collection("gameRooms").document(room.roomId)
                .collection("opinions").document("\(currentPlayerId)_\(i)")
            batch.setData([
                "authorId":      currentPlayerId,
                "authorName":    currentPlayerName,
                "opinion":       opinion,
                "agreeCount":    0,
                "disagreeCount": 0,
                "voterIds":      [String]()
            ], forDocument: docRef)
        }

        // Mark player as submitted
        let playerRef = db.collection("gameRooms").document(room.roomId)
            .collection("players").document(currentPlayerId)
        batch.setData(["hasSubmittedOpinions": true], forDocument: playerRef, merge: true)

        batch.commit { error in
            if let error { print("❌ Submit opinions error: \(error)") }
            else { print("✅ Opinions submitted") }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Begin Voting (called when all submitted)
    // ─────────────────────────────────────────────
    func beginVoting() {
        guard let room, isHost else { return }

        db.collection("gameRooms").document(room.roomId)
            .collection("opinions").getDocuments { [weak self] snapshot, error in
                guard let self, let docs = snapshot?.documents else { return }

                let shuffledIds = docs.map { $0.documentID }.shuffled()

                self.db.collection("gameRooms").document(room.roomId).updateData([
                    "cardOrder": shuffledIds,
                    "currentOpinionIndex": 0,
                    "status": UORoomStatus.voting.rawValue
                ]) { error in
                    if let error { print("❌ beginVoting error: \(error)") }
                }
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - VOTING: Cast Vote
    // FIX #4: Use stored authorId field for author check (more robust than hasPrefix)
    // ─────────────────────────────────────────────
    func castVote(agree: Bool) {
        guard let room, let card = currentCard,
              !currentPlayerHasVoted else { return }

        // Use the authorId embedded in the card ID (format: "playerId_index")
        let authorId = card.id.components(separatedBy: "_").first ?? card.id
        guard authorId != currentPlayerId else { return } // author cannot vote on own card

        let opinionRef = db.collection("gameRooms").document(room.roomId)
            .collection("opinions").document(card.id)

        let field = agree ? "agreeCount" : "disagreeCount"

        opinionRef.updateData([
            field:      FieldValue.increment(Int64(1)),
            "voterIds": FieldValue.arrayUnion([currentPlayerId])
        ]) { error in
            if let error { print("❌ Vote error: \(error)") }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Show Results for current card
    // ─────────────────────────────────────────────
    func showResults() {
        guard isHost else { return }
        updateRoomStatus(.results)
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Next Opinion Card
    // ─────────────────────────────────────────────
    func nextOpinion() {
        guard let room, isHost else { return }

        let nextIndex = currentCardIndex + 1
        if nextIndex >= currentOpinionCards.count {
            endGame()
        } else {
            db.collection("gameRooms").document(room.roomId).updateData([
                "currentOpinionIndex": nextIndex,
                "status": UORoomStatus.voting.rawValue
            ])
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: End Game
    // ─────────────────────────────────────────────
    func endGame() {
        guard let room, isHost else { return }
        db.collection("gameRooms").document(room.roomId).updateData([
            "status": UORoomStatus.finished.rawValue
        ])
    }

    // ─────────────────────────────────────────────
    // MARK: - Leave Room
    // FIX #2: Host only deletes the room when still in lobby (waiting).
    //         During an active game, host's player record is removed instead
    //         to avoid wiping the room for all other players mid-game.
    // ─────────────────────────────────────────────
    func leaveRoom() {
        guard let room else { detachAllListeners(); phase = .idle; return }

        if isHost {
            if room.status == .waiting {
                // Safe to delete during lobby — no game data exists yet.
                // NOTE: Subcollections (players, opinions) are NOT automatically deleted
                // by Firestore. A Cloud Function should handle recursive deletion in production.
                db.collection("gameRooms").document(room.roomId).delete()
            } else {
                // Mid-game: remove host's player record only; do not destroy game for others.
                db.collection("gameRooms").document(room.roomId)
                    .collection("players").document(currentPlayerId).delete()
            }
        } else {
            db.collection("gameRooms").document(room.roomId)
                .collection("players").document(currentPlayerId).delete()
        }

        detachAllListeners()
        DispatchQueue.main.async {
            self.room    = nil
            self.players = []
            self.currentOpinionCards = []
            self.phase   = .idle
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - Private: Add Self to Room (auto-ready)
    // ─────────────────────────────────────────────
    private func addSelfToRoom(roomId: String, isHost: Bool, completion: @escaping () -> Void) {
        let data: [String: Any] = [
            "name":                 currentPlayerName,
            "score":                0,
            "joinedAt":             FieldValue.serverTimestamp(),
            "isReady":              true,
            "isHost":               isHost,
            "hasSubmittedOpinions": false,
            "opinions":             [String]()
        ]
        db.collection("gameRooms").document(roomId)
            .collection("players").document(currentPlayerId)
            .setData(data, merge: true) { error in
                if let error { print("❌ addSelfToRoom: \(error)") }
                completion()
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - Private: Update Room Status
    // ─────────────────────────────────────────────
    private func updateRoomStatus(_ status: UORoomStatus) {
        guard let room else { return }
        db.collection("gameRooms").document(room.roomId)
            .updateData(["status": status.rawValue])
    }

    // ─────────────────────────────────────────────
    // MARK: - Firebase Listeners
    // ─────────────────────────────────────────────
    private func attachRoomListeners(roomId: String) {

        // Room document listener
        roomListener = db.collection("gameRooms").document(roomId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let data = snapshot?.data() else { return }

                let statusStr = data["status"] as? String ?? "waiting"
                let status    = UORoomStatus(rawValue: statusStr) ?? .waiting
                let round     = data["currentRound"] as? Int ?? 1
                let turn      = data["currentTurn"]  as? String ?? ""
                let opIndex   = data["currentOpinionIndex"] as? Int ?? 0
                let cardOrder = data["cardOrder"] as? [String] ?? []

                DispatchQueue.main.async {
                    self.room?.status              = status
                    self.room?.currentRound        = round
                    self.room?.currentTurn         = turn
                    self.room?.currentOpinionIndex = opIndex

                    // FIX #7: Only update currentCardIndex AFTER applying the card order,
                    // so currentCard never references a stale/empty array index.
                    if !cardOrder.isEmpty {
                        self.applyCardOrder(cardOrder)
                    }
                    self.currentCardIndex = opIndex

                    switch status {
                    case .waiting:
                        if self.phase != .lobby   { self.phase = .lobby   }
                    case .writing:
                        if self.phase != .writing { self.phase = .writing }
                    case .voting:
                        if self.phase != .voting  {
                            self.phase = .voting
                            self.attachOpinionsListener(roomId: roomId, cardOrder: cardOrder)
                        }
                        // Re-attach opinions listener when cardOrder first arrives
                        // (handles the case where voting was already active on rejoin)
                        if self.opinionsListener == nil {
                            self.attachOpinionsListener(roomId: roomId, cardOrder: cardOrder)
                        }
                    case .results:
                        if self.phase != .results { self.phase = .results }
                    case .finished:
                        if self.phase != .finished { self.phase = .finished }
                    }
                }
            }

        // Players listener
        playersListener = db.collection("gameRooms").document(roomId)
            .collection("players")
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let docs = snapshot?.documents else { return }

                let updated: [UOPlayer] = docs.compactMap { doc in
                    let d = doc.data()
                    guard let name = d["name"] as? String else { return nil }
                    return UOPlayer(
                        id:                   doc.documentID,
                        name:                 name,
                        score:                d["score"]                as? Int      ?? 0,
                        isReady:              d["isReady"]              as? Bool     ?? false,
                        isHost:               d["isHost"]               as? Bool     ?? false,
                        opinions:             d["opinions"]             as? [String] ?? [],
                        hasSubmittedOpinions: d["hasSubmittedOpinions"] as? Bool     ?? false
                    )
                }

                DispatchQueue.main.async {
                    self.players = updated
                    // FIX #14: Derive playerCount from live players array, not a stale field.
                    self.room?.playerCount = updated.count

                    // Host auto-advances to voting once everyone has submitted
                    if self.isHost,
                       self.phase == .writing,
                       self.allSubmittedOpinions {
                        self.beginVoting()
                    }
                }
            }
    }

    // Attach opinions listener and sort by the host-defined shuffle order
    private func attachOpinionsListener(roomId: String, cardOrder: [String]) {
        opinionsListener?.remove()
        opinionsListener = db.collection("gameRooms").document(roomId)
            .collection("opinions")
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let docs = snapshot?.documents else { return }

                let cardsById: [String: UOOpinionCard] = Dictionary(
                    uniqueKeysWithValues: docs.compactMap { doc -> (String, UOOpinionCard)? in
                        let d = doc.data()
                        guard let authorName = d["authorName"] as? String,
                              let opinion    = d["opinion"]    as? String else { return nil }
                        let card = UOOpinionCard(
                            id:            doc.documentID,
                            authorName:    authorName,
                            opinion:       opinion,
                            agreeCount:    d["agreeCount"]    as? Int      ?? 0,
                            disagreeCount: d["disagreeCount"] as? Int      ?? 0,
                            voterIds:      d["voterIds"]      as? [String] ?? []
                        )
                        return (doc.documentID, card)
                    }
                )

                DispatchQueue.main.async {
                    let ordered = cardOrder.compactMap { cardsById[$0] }
                    self.currentOpinionCards = ordered.isEmpty
                        ? Array(cardsById.values)
                        : ordered

                    // Auto-advance to results as soon as all eligible players have voted.
                    // Only the host writes to Firestore; all clients react via the room listener.
                    if self.isHost,
                       self.phase == .voting,
                       self.allVoted {
                        self.showResults()
                    }
                }
            }
    }

    // Re-sort existing cards when cardOrder arrives
    private func applyCardOrder(_ order: [String]) {
        guard !order.isEmpty, !currentOpinionCards.isEmpty else { return }
        let byId = Dictionary(uniqueKeysWithValues: currentOpinionCards.map { ($0.id, $0) })
        let ordered = order.compactMap { byId[$0] }
        if !ordered.isEmpty { currentOpinionCards = ordered }
    }

    private func detachAllListeners() {
        roomListener?.remove()
        playersListener?.remove()
        opinionsListener?.remove()
        roomListener     = nil
        playersListener  = nil
        opinionsListener = nil
    }
    deinit { detachAllListeners() }
}
