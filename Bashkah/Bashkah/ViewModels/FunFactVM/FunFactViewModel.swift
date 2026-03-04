//
//  FunFactViewModel.swift
//  Bashkah
//
//  Features:
//  - 10-second voting timer per fact (host writes roundStartedAt to Firestore)
//  - Auto-advance after answer reveal (host fires nextFact after 4 sec)
//  - Ranking: score DESC → avgResponseTime ASC (faster correct answers win tiebreaker)
//  - responseTimeMs stored per vote; player avgResponseTime updated via incremental avg
//

import Foundation
import SwiftUI
import FirebaseFirestore

// MARK: - Game Phase
enum FFGamePhase: Equatable {
    case idle
    case creatingRoom
    case joiningRoom
    case lobby
    case writing
    case voting
    case showingAnswer
    case finished
    case error(String)
}

// MARK: - Game Config
enum FFGameConfig {
    static let factsPerPlayer: Int = 5
    static let votingSeconds:  Int = 10
    static let revealSeconds:  Int = 4
}

// MARK: - Models
struct FFRoom {
    let roomId:            String
    let roomNumber:        String
    let hostId:            String
    var currentFactDocId:  String
    var currentRoundIndex: Int
    var totalFacts:        Int
    var factOrder:         [String]
    var playerCount:       Int    = 0
    var status:            String = "waiting"
    var roundStartedAt:    Date?
}

struct FFPlayer: Identifiable, Hashable {
    let id:                String
    let name:              String
    var score:             Int
    var isHost:            Bool
    var isReady:           Bool
    var hasSubmittedFacts: Bool
    var avgResponseTime:   Double   // ms — lower = faster, tiebreaker
    var totalCorrectVotes: Int
}

struct FFFactCard: Identifiable {
    let id:         String
    let authorId:   String
    let authorName: String
    let text:       String
    var voterIds:   [String]
}

struct FFPlayerScore: Identifiable {
    let id:              String
    let name:            String
    let score:           Int
    let avgResponseTime: Double
    let rank:            Int
}

// MARK: - ViewModel
class FunFactViewModel: ObservableObject {

    // MARK: - Published State
    @Published var phase:   FFGamePhase = .idle
    @Published var room:    FFRoom?
    @Published var players: [FFPlayer] = []

    // Writing phase
    @Published var currentFactIndex: Int = 0

    // Voting phase
    @Published var currentFact:           FFFactCard?
    @Published var currentRoundIndex:     Int    = 0
    @Published var totalFacts:            Int    = 0
    @Published var selectedVoteId:        String? = nil
    @Published var showingAnswer:         Bool   = false
    @Published var currentPlayerHasVoted: Bool   = false

    /// Countdown seconds left for voting (10 → 0)
    @Published var votingSecondsLeft: Int = FFGameConfig.votingSeconds
    /// Countdown seconds left for answer reveal (4 → 0)
    @Published var revealSecondsLeft: Int = FFGameConfig.revealSeconds

    // Results
    @Published var finalResults: [FFPlayerScore] = []

    // UI helpers
    @Published var showExitAlert: Bool   = false
    @Published var errorMessage:  String? = nil

    // MARK: - Firebase
    private let db = Firestore.firestore()
    private var roomListener:    ListenerRegistration?
    private var playersListener: ListenerRegistration?
    private var factsListener:   ListenerRegistration?

    // Timers
    private var votingTimer: Timer?
    private var revealTimer: Timer?

    // Guards
    private var didBeginVoting:      Bool   = false
    private var didShowAnswer:        Bool   = false
    private var currentVotingFactId:  String = ""

    // Timestamp from Firestore for accurate response time
    private var roundStartDate: Date?

    // MARK: - Stable Identity
    var currentPlayerId: String {
        if let id = UserDefaults.standard.string(forKey: "playerId"), !id.isEmpty { return id }
        let newId = UUID().uuidString
        UserDefaults.standard.set(newId, forKey: "playerId")
        return newId
    }
    var currentPlayerName: String {
        guard let n = UserDefaults.standard.string(forKey: "playerName"),
              !n.trimmingCharacters(in: .whitespaces).isEmpty else { return "مجهول" }
        return n
    }

    // MARK: - Computed
    var isHost: Bool          { room?.hostId == currentPlayerId }
    var canStartWriting: Bool { isHost && players.count >= 2 }
    var roomNumber: String    { room?.roomNumber ?? "-----" }

    var allSubmittedFacts: Bool {
        !players.isEmpty && players.allSatisfy { $0.hasSubmittedFacts }
    }

    var allVoted: Bool {
        guard let fact = currentFact else { return false }
        let eligible = players.filter { $0.id != fact.authorId }
        guard !eligible.isEmpty else { return true }
        return fact.voterIds.count >= eligible.count
    }

    // MARK: - Init
    init() {}

    // ─────────────────────────────────────────────
    // MARK: - HOST: Create Room
    // ─────────────────────────────────────────────
    func createRoom() {
        let number = String(format: "%05d", Int.random(in: 10000...99999))
        phase = .creatingRoom
        didBeginVoting = false

        let roomId = "fact_\(number)"
        let data: [String: Any] = [
            "hostId":              currentPlayerId,
            "gameType":            "fact",
            "status":              "waiting",
            "createdAt":           FieldValue.serverTimestamp(),
            "currentFactDocId":    "",
            "currentRoundIndex":   0,
            "totalFacts":          0,
            "factOrder":           [String](),
            "currentPhase":        "lobby",
            "roundStartedAt":      FieldValue.serverTimestamp()
        ]

        db.collection("gameRooms").document(roomId).setData(data, merge: true) { [weak self] error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { self.phase = .error("فشل إنشاء الغرفة: \(error.localizedDescription)") }
                return
            }
            self.addSelfToRoom(roomId: roomId, isHost: true) {
                DispatchQueue.main.async {
                    self.room = FFRoom(
                        roomId: roomId, roomNumber: number,
                        hostId: self.currentPlayerId,
                        currentFactDocId: "",
                        currentRoundIndex: 0,
                        totalFacts: 0,
                        factOrder: []
                    )
                    self.phase = .lobby
                    self.attachListeners(roomId: roomId)
                }
            }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - JOINER: Join Room
    // ─────────────────────────────────────────────
    func joinRoom(code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { phase = .error("الرجاء إدخال رقم الغرفة"); return }

        phase = .joiningRoom
        didBeginVoting = false
        let roomId = "fact_\(trimmed)"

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
            let phaseStr = data["currentPhase"] as? String ?? ""
            guard phaseStr == "lobby" else {
                DispatchQueue.main.async { self.phase = .error("اللعبة بدأت بالفعل") }
                return
            }

            self.addSelfToRoom(roomId: roomId, isHost: false) {
                DispatchQueue.main.async {
                    self.room = FFRoom(
                        roomId: roomId,
                        roomNumber: trimmed,
                        hostId: data["hostId"] as? String ?? "",
                        currentFactDocId: data["currentFactDocId"] as? String ?? "",
                        currentRoundIndex: data["currentRoundIndex"] as? Int ?? 0,
                        totalFacts: data["totalFacts"] as? Int ?? 0,
                        factOrder: data["factOrder"] as? [String] ?? []
                    )
                    self.phase = .lobby
                    self.attachListeners(roomId: roomId)
                }
            }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - LOBBY: Host starts writing phase
    // ─────────────────────────────────────────────
    func startWritingPhase() {
        guard isHost, canStartWriting, let room else { return }
        db.collection("gameRooms").document(room.roomId).updateData([
            "currentPhase": "writing",
            "status":       "playing"
        ]) { error in
            if let error { print("❌ startWritingPhase: \(error)") }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - WRITING: Submit Facts
    // ─────────────────────────────────────────────
    func submitFacts(_ facts: [String]) {
        guard let room else { return }

        if let me = players.first(where: { $0.id == currentPlayerId }), me.hasSubmittedFacts {
            print("⚠️ submitFacts: already submitted, ignoring")
            return
        }

        let batch = db.batch()

        for (i, text) in facts.prefix(FFGameConfig.factsPerPlayer).enumerated() {
            let ref = db.collection("gameRooms").document(room.roomId)
                .collection("facts").document("\(currentPlayerId)_\(i)")
            batch.setData([
                "authorId":   currentPlayerId,
                "authorName": currentPlayerName,
                "text":       text,
                "orderIndex": -1,
                "voterIds":   [String](),
                "votes":      [String: Any]()
            ], forDocument: ref)
        }

        let playerRef = db.collection("gameRooms").document(room.roomId)
            .collection("players").document(currentPlayerId)
        batch.setData(["hasSubmittedFacts": true, "isReady": true],
                      forDocument: playerRef, merge: true)

        batch.commit { error in
            if let error { print("❌ submitFacts: \(error)") }
            else { print("✅ Facts submitted") }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Begin Voting
    // ─────────────────────────────────────────────
    func beginVoting() {
        guard let room, isHost, !didBeginVoting else { return }
        didBeginVoting = true

        db.collection("gameRooms").document(room.roomId)
            .collection("facts").getDocuments { [weak self] snapshot, error in
                guard let self, let docs = snapshot?.documents, !docs.isEmpty else {
                    self?.didBeginVoting = false
                    return
                }

                let shuffledIds = docs.map { $0.documentID }.shuffled()
                let firstDocId  = shuffledIds[0]

                guard let firstDoc = docs.first(where: { $0.documentID == firstDocId }) else {
                    self.didBeginVoting = false; return
                }
                let fd = firstDoc.data()

                let batch = self.db.batch()
                for (i, docId) in shuffledIds.enumerated() {
                    if let doc = docs.first(where: { $0.documentID == docId }) {
                        batch.updateData(["orderIndex": i], forDocument: doc.reference)
                    }
                }
                let roomRef = self.db.collection("gameRooms").document(room.roomId)
                batch.updateData([
                    "factOrder":              shuffledIds,
                    "totalFacts":             shuffledIds.count,
                    "currentRoundIndex":      0,
                    "currentFactDocId":       firstDocId,
                    "currentPhase":           "voting",
                    "roundStartedAt":         FieldValue.serverTimestamp(),
                    "currentFact.authorId":   fd["authorId"]   as? String ?? "",
                    "currentFact.authorName": fd["authorName"] as? String ?? "",
                    "currentFact.text":       fd["text"]       as? String ?? "",
                    "currentFact.voterIds":   [String]()
                ], forDocument: roomRef)

                batch.commit { error in
                    if let error {
                        print("❌ beginVoting batch: \(error)")
                        self.didBeginVoting = false
                    }
                }
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - VOTING: Cast Vote
    // Records responseTimeMs for tiebreaker calculation.
    // ─────────────────────────────────────────────
    func castVote(forPlayerId playerId: String) {
        guard let room, let fact = currentFact,
              !currentPlayerHasVoted,
              fact.authorId != currentPlayerId
        else { return }

        // Time elapsed since round started (use server timestamp for accuracy)
        let responseTimeMs: Double
        if let start = roundStartDate {
            responseTimeMs = min(Date().timeIntervalSince(start) * 1000.0,
                                 Double(FFGameConfig.votingSeconds * 1000))
        } else {
            responseTimeMs = Double(FFGameConfig.votingSeconds * 1000)
        }

        let isCorrect = (playerId == fact.authorId)
        let factRef   = db.collection("gameRooms").document(room.roomId)
                          .collection("facts").document(fact.id)

        factRef.updateData([
            "voterIds":                                FieldValue.arrayUnion([currentPlayerId]),
            "votes.\(currentPlayerId).chosenId":       playerId,
            "votes.\(currentPlayerId).isCorrect":      isCorrect,
            "votes.\(currentPlayerId).responseTimeMs": responseTimeMs
        ]) { error in
            if let error { print("❌ castVote: \(error)") }
        }

        DispatchQueue.main.async {
            self.selectedVoteId        = playerId == "__timeout__" ? nil : playerId
            self.currentPlayerHasVoted = true
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - LOCAL TIMER: Voting countdown (10 sec)
    // Each client runs its own smooth UI timer.
    // At 0 → auto-submit timeout vote for non-voted players.
    // ─────────────────────────────────────────────
    func startVotingTimer(forFactId factId: String) {
        guard factId != currentVotingFactId else { return }
        currentVotingFactId = factId
        stopVotingTimer()
        votingSecondsLeft = FFGameConfig.votingSeconds

        votingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.async {
                if self.votingSecondsLeft > 0 {
                    self.votingSecondsLeft -= 1
                } else {
                    self.stopVotingTimer()
                    // Auto-submit timeout if player hasn't voted and isn't the author
                    if !self.currentPlayerHasVoted,
                       self.currentFact?.authorId != self.currentPlayerId {
                        self.castVote(forPlayerId: "__timeout__")
                    }
                    // Host: force show answer even if not everyone voted
                    if self.isHost && !self.didShowAnswer {
                        self.showAnswer()
                    }
                }
            }
        }
    }

    func stopVotingTimer() {
        votingTimer?.invalidate()
        votingTimer = nil
    }

    // ─────────────────────────────────────────────
    // MARK: - LOCAL TIMER: Reveal countdown (4 sec)
    // All clients show countdown. Only host fires nextFact at 0.
    // ─────────────────────────────────────────────
    func startRevealTimer() {
        stopRevealTimer()
        revealSecondsLeft = FFGameConfig.revealSeconds

        revealTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.async {
                if self.revealSecondsLeft > 0 {
                    self.revealSecondsLeft -= 1
                } else {
                    self.stopRevealTimer()
                    if self.isHost { self.nextFact() }
                }
            }
        }
    }

    func stopRevealTimer() {
        revealTimer?.invalidate()
        revealTimer = nil
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Show Answer
    // ─────────────────────────────────────────────
    func showAnswer() {
        guard isHost, let room, !didShowAnswer else { return }
        didShowAnswer = true
        stopVotingTimer()

        scoreCurrentFact {
            self.db.collection("gameRooms").document(room.roomId)
                .updateData(["currentPhase": "showingAnswer"]) { error in
                    if let error { print("❌ showAnswer: \(error)") }
                }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Advance to next fact
    // ─────────────────────────────────────────────
    func nextFact() {
        guard let room, isHost else { return }
        didShowAnswer = false
        let nextIndex = currentRoundIndex + 1

        if nextIndex >= totalFacts {
            endGame()
            return
        }

        let nextDocId = room.factOrder[nextIndex]

        db.collection("gameRooms").document(room.roomId)
            .collection("facts").document(nextDocId)
            .getDocument { [weak self] snapshot, _ in
                guard let self, let fd = snapshot?.data() else { return }

                self.db.collection("gameRooms").document(room.roomId).updateData([
                    "currentRoundIndex":      nextIndex,
                    "currentFactDocId":       nextDocId,
                    "currentPhase":           "voting",
                    "roundStartedAt":         FieldValue.serverTimestamp(),
                    "currentFact.authorId":   fd["authorId"]   as? String ?? "",
                    "currentFact.authorName": fd["authorName"] as? String ?? "",
                    "currentFact.text":       fd["text"]       as? String ?? "",
                    "currentFact.voterIds":   [String]()
                ]) { error in
                    if let error { print("❌ nextFact: \(error)") }
                }

                self.attachFactsListener(roomId: room.roomId, factDocId: nextDocId)
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: End Game
    // ─────────────────────────────────────────────
    func endGame() {
        guard let room, isHost else { return }
        db.collection("gameRooms").document(room.roomId).updateData([
            "currentPhase": "results",
            "status":       "finished"
        ])
    }

    // ─────────────────────────────────────────────
    // MARK: - Leave Room
    // ─────────────────────────────────────────────
    func leaveRoom() {
        stopVotingTimer()
        stopRevealTimer()
        guard let room else { detachAllListeners(); phase = .idle; return }

        if isHost {
            if room.status == "waiting" {
                db.collection("gameRooms").document(room.roomId).delete()
            } else {
                db.collection("gameRooms").document(room.roomId)
                    .collection("players").document(currentPlayerId).delete()
            }
        } else {
            db.collection("gameRooms").document(room.roomId)
                .collection("players").document(currentPlayerId).delete()
        }

        detachAllListeners()
        DispatchQueue.main.async {
            self.room         = nil
            self.players      = []
            self.currentFact  = nil
            self.finalResults = []
            self.phase        = .idle
        }
    }

    func handleLeaveRoom() { leaveRoom() }
    func copyRoomNumber()   { UIPasteboard.general.string = room?.roomNumber }

    // ─────────────────────────────────────────────
    // MARK: - Private: Add Self to Room
    // ─────────────────────────────────────────────
    private func addSelfToRoom(roomId: String, isHost: Bool, completion: @escaping () -> Void) {
        let data: [String: Any] = [
            "name":              currentPlayerName,
            "score":             0,
            "joinedAt":          FieldValue.serverTimestamp(),
            "isHost":            isHost,
            "isReady":           false,
            "hasSubmittedFacts": false,
            "avgResponseTime":   0.0,
            "totalCorrectVotes": 0
        ]
        db.collection("gameRooms").document(roomId)
            .collection("players").document(currentPlayerId)
            .setData(data, merge: true) { error in
                if let error { print("❌ addSelfToRoom: \(error)") }
                completion()
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - Private: Score current fact (host only)
    // Awards +1 coin per correct vote.
    // Updates avgResponseTime using incremental average (only for correct votes).
    // Formula: newAvg = oldAvg + (newValue - oldAvg) / newCount
    // ─────────────────────────────────────────────
    private func scoreCurrentFact(completion: @escaping () -> Void) {
        guard let room, isHost, !room.currentFactDocId.isEmpty else {
            completion(); return
        }

        let docId  = room.currentFactDocId
        let roomId = room.roomId

        db.collection("gameRooms").document(roomId)
            .collection("facts").document(docId)
            .getDocument { [weak self] snapshot, _ in
                guard let self, let data = snapshot?.data() else { completion(); return }

                let votesMap = data["votes"] as? [String: [String: Any]] ?? [:]
                guard !votesMap.isEmpty else { completion(); return }

                let voterIds = Array(votesMap.keys)

                // Fetch current player stats to compute incremental average
                self.db.collection("gameRooms").document(roomId)
                    .collection("players")
                    .whereField(FieldPath.documentID(), in: voterIds)
                    .getDocuments { [weak self] playersSnap, _ in
                        guard let self else { completion(); return }

                        let playerDocs = playersSnap?.documents ?? []
                        let batch = self.db.batch()

                        for (voterId, voteData) in votesMap {
                            let isCorrect  = voteData["isCorrect"]      as? Bool   ?? false
                            let responseMs = voteData["responseTimeMs"] as? Double
                                            ?? Double(FFGameConfig.votingSeconds * 1000)
                            let playerRef  = self.db.collection("gameRooms").document(roomId)
                                               .collection("players").document(voterId)

                            if isCorrect {
                                batch.updateData(["score": FieldValue.increment(Int64(1))], forDocument: playerRef)

                                if let playerDoc = playerDocs.first(where: { $0.documentID == voterId }) {
                                    let pd       = playerDoc.data()
                                    let oldAvg   = pd["avgResponseTime"]   as? Double ?? 0.0
                                    let oldCount = pd["totalCorrectVotes"] as? Int    ?? 0
                                    let newCount = oldCount + 1
                                    let newAvg   = oldAvg + (responseMs - oldAvg) / Double(newCount)
                                    batch.updateData([
                                        "avgResponseTime":   newAvg,
                                        "totalCorrectVotes": newCount
                                    ], forDocument: playerRef)
                                }
                            }
                        }

                        batch.commit { _ in completion() }
                    }
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - Firebase Listeners
    // ─────────────────────────────────────────────
    private func attachListeners(roomId: String) {

        // ── 1. Room listener ──
        roomListener = db.collection("gameRooms").document(roomId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let data = snapshot?.data() else { return }

                let phaseStr   = data["currentPhase"]     as? String   ?? "lobby"
                let factDocId  = data["currentFactDocId"]  as? String   ?? ""
                let roundIndex = data["currentRoundIndex"] as? Int      ?? 0
                let total      = data["totalFacts"]         as? Int      ?? 0
                let factOrder  = data["factOrder"]          as? [String] ?? []
                let statusStr  = data["status"]             as? String   ?? "waiting"

                let startedAtDate: Date? = (data["roundStartedAt"] as? Timestamp)?.dateValue()

                // Nested currentFact map
                let factMap        = data["currentFact"]  as? [String: Any] ?? [:]
                let factAuthorId   = factMap["authorId"]   as? String   ?? ""
                let factAuthorName = factMap["authorName"] as? String   ?? ""
                let factText       = factMap["text"]       as? String   ?? ""
                let factVoterIds   = factMap["voterIds"]   as? [String] ?? []

                DispatchQueue.main.async {
                    self.room?.currentFactDocId  = factDocId
                    self.room?.currentRoundIndex = roundIndex
                    self.room?.totalFacts        = total
                    self.room?.factOrder         = factOrder
                    self.room?.status            = statusStr
                    self.room?.roundStartedAt    = startedAtDate

                    self.currentRoundIndex = roundIndex
                    self.totalFacts        = total

                    // New fact arrived
                    if !factDocId.isEmpty, factDocId != self.currentFact?.id {
                        self.currentFact = FFFactCard(
                            id:         factDocId,
                            authorId:   factAuthorId,
                            authorName: factAuthorName,
                            text:       factText,
                            voterIds:   factVoterIds
                        )
                        self.selectedVoteId        = nil
                        self.currentPlayerHasVoted = false
                        self.roundStartDate        = startedAtDate
                        self.attachFactsListener(roomId: roomId, factDocId: factDocId)
                    }

                    switch phaseStr {
                    case "lobby":
                        if self.phase != .lobby { self.phase = .lobby }

                    case "writing":
                        if self.phase != .writing { self.phase = .writing }

                    case "voting":
                        self.showingAnswer = false
                        self.didShowAnswer = false
                        if self.phase != .voting { self.phase = .voting }
                        // Start local 10-second countdown
                        if let factId = self.currentFact?.id {
                            self.roundStartDate = startedAtDate
                            self.startVotingTimer(forFactId: factId)
                        }
                        if self.isHost && self.allVoted { self.showAnswer() }

                    case "showingAnswer":
                        self.showingAnswer = true
                        self.stopVotingTimer()
                        if self.phase != .showingAnswer { self.phase = .showingAnswer }
                        // 4-second reveal countdown; only host fires nextFact at 0
                        self.startRevealTimer()

                    case "results":
                        if self.phase != .finished {
                            self.phase = .finished
                            self.loadFinalScores()
                        }

                    default: break
                    }
                }
            }

        // ── 2. Players listener ──
        playersListener = db.collection("gameRooms").document(roomId)
            .collection("players")
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let docs = snapshot?.documents else { return }

                let updated: [FFPlayer] = docs.compactMap { doc in
                    let d = doc.data()
                    guard let name = d["name"] as? String else { return nil }
                    return FFPlayer(
                        id:                doc.documentID,
                        name:              name,
                        score:             d["score"]             as? Int    ?? 0,
                        isHost:            d["isHost"]            as? Bool   ?? false,
                        isReady:           d["isReady"]           as? Bool   ?? false,
                        hasSubmittedFacts: d["hasSubmittedFacts"] as? Bool   ?? false,
                        avgResponseTime:   d["avgResponseTime"]   as? Double ?? 0.0,
                        totalCorrectVotes: d["totalCorrectVotes"] as? Int    ?? 0
                    )
                }

                DispatchQueue.main.async {
                    self.players           = updated
                    self.room?.playerCount = updated.count

                    if self.isHost, self.phase == .writing, self.allSubmittedFacts {
                        self.beginVoting()
                    }
                }
            }
    }

    // ── 3. Facts listener — re-attached per fact doc ──
    private func attachFactsListener(roomId: String, factDocId: String) {
        guard !factDocId.isEmpty else { return }
        factsListener?.remove()
        factsListener = db.collection("gameRooms").document(roomId)
            .collection("facts").document(factDocId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let data = snapshot?.data() else { return }

                let voterIds = data["voterIds"] as? [String] ?? []
                DispatchQueue.main.async {
                    self.currentFact?.voterIds     = voterIds
                    self.currentPlayerHasVoted     = voterIds.contains(self.currentPlayerId)

                    if self.isHost,
                       self.phase == .voting,
                       self.allVoted {
                        self.showAnswer()
                    }
                }
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - Load Final Scores
    // Sort: score DESC → avgResponseTime ASC (speed tiebreaker).
    // Players with 0 correct votes rank last regardless of score edge cases.
    // ─────────────────────────────────────────────
    func loadFinalScores() {
        guard let room else { return }
        db.collection("gameRooms").document(room.roomId)
            .collection("players")
            .getDocuments { [weak self] snapshot, _ in
                guard let self, let docs = snapshot?.documents else { return }

                typealias Entry = (score: Int, avg: Double, id: String, name: String)
                let unsorted: [Entry] = docs.map { doc in
                    let d = doc.data()
                    return (
                        score: d["score"]           as? Int    ?? 0,
                        avg:   d["avgResponseTime"] as? Double ?? 0.0,
                        id:    doc.documentID,
                        name:  d["name"]            as? String ?? ""
                    )
                }

                // Higher score wins. Equal score → lower avgResponseTime wins.
                // avg == 0 means no correct answers → rank after everyone who has correct answers.
                let sorted = unsorted.sorted { a, b in
                    if a.score != b.score { return a.score > b.score }
                    // Both have no correct votes — treat as equal
                    if a.avg == 0 && b.avg == 0 { return false }
                    // a has no correct votes → b ranks higher
                    if a.avg == 0 { return false }
                    // b has no correct votes → a ranks higher
                    if b.avg == 0 { return true }
                    // Both have correct votes → faster wins
                    return a.avg < b.avg
                }

                let scores = sorted.enumerated().map { idx, e in
                    FFPlayerScore(
                        id:              e.id,
                        name:            e.name,
                        score:           e.score,
                        avgResponseTime: e.avg,
                        rank:            idx + 1
                    )
                }

                DispatchQueue.main.async { self.finalResults = scores }

                // ── Persist earned coins + stats to each player's global /players profile ──
                // coins += score earned this game, totalGames += 1, wins += 1 for rank-1 player
                let batch = self.db.batch()
                for (idx, entry) in sorted.enumerated() {
                    let profileRef = self.db.collection("players").document(entry.id)
                    var update: [String: Any] = [
                        "coins":      FieldValue.increment(Int64(entry.score)),
                        "totalGames": FieldValue.increment(Int64(1))
                    ]
                    if idx == 0 { update["wins"] = FieldValue.increment(Int64(1)) }
                    batch.setData(update, forDocument: profileRef, merge: true)
                }
                batch.commit { error in
                    if let error { print("❌ persist coins: \(error)") }
                    else { print("✅ Coins saved to player profiles") }
                }
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - Cleanup
    // ─────────────────────────────────────────────
    private func detachAllListeners() {
        roomListener?.remove();    roomListener    = nil
        playersListener?.remove(); playersListener = nil
        factsListener?.remove();   factsListener   = nil
    }

    deinit {
        stopVotingTimer()
        stopRevealTimer()
        detachAllListeners()
    }
}
