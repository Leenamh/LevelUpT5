//
//  TTGamePhase.swift
//  Bashkah
//
//  Trending Topic game — Firebase architecture mirrors FunFact/UnpopularOpinion.
//  No coins. Host controls "next topic" button.
//  Topics are shuffled server-side by host so all clients see the same order.
//

import Foundation
import SwiftUI
import UIKit
import FirebaseFirestore

// MARK: - Phase
enum TTGamePhase: Equatable {
    case idle
    case creatingRoom
    case joiningRoom
    case lobby
    case playing        // host advances topics one by one
    case finished
    case error(String)
}

// MARK: - Config & Topics
enum TTGameConfig {
    static let topics: [String] = [
        "دوام رمضان",
        "عيد الفطر",
        "صلاة التراويح",
        "يوم التأسيس السعودي",
        "مسلسل شارع الأعشى",
        "عشر الاواخر",
        "2026 Winter Olympics – Ice Hockey",
        "The Walking Dead الجديد",
        "فعاليات بوليفارد وورلد",
        "مسلسلات رمضان",
        "كأس العالم للأندية",
        "دوري روشن",
        "دوري أبطال أوروبا",
        "موسم الرياض"
    ]
}

// MARK: - Models
struct TTRoom {
    let roomId:           String
    let roomNumber:       String
    let hostId:           String
    var currentIndex:     Int
    var topicOrder:       [Int]    // shuffled indices into TTGameConfig.topics
    var totalTopics:      Int
    var status:           String   // "waiting" | "playing" | "finished"
    var playerCount:      Int      = 0
}

struct TTPlayer: Identifiable, Hashable {
    let id:     String
    let name:   String
    var isHost: Bool
}

// MARK: - ViewModel
class TrendingTopicViewModel: ObservableObject {

    // MARK: - Published
    @Published var phase:          TTGamePhase = .idle
    @Published var room:           TTRoom?
    @Published var players:        [TTPlayer]  = []
    @Published var currentIndex:   Int         = 0
    @Published var totalTopics:    Int         = 0
    @Published var topicOrder:     [Int]       = []

    // MARK: - Firebase
    private let db = Firestore.firestore()
    private var roomListener:    ListenerRegistration?
    private var playersListener: ListenerRegistration?

    // MARK: - Identity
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
    var isHost: Bool { room?.hostId == currentPlayerId }
    var canStart: Bool { isHost && players.count >= 2 }

    /// Current topic string derived from the shuffled order
    var currentTopic: String {
        guard !topicOrder.isEmpty, currentIndex < topicOrder.count else { return "" }
        let idx = topicOrder[currentIndex]
        guard idx < TTGameConfig.topics.count else { return "" }
        return TTGameConfig.topics[idx]
    }

    var isLastTopic: Bool { currentIndex + 1 >= totalTopics }

    // MARK: - Init
    init() {}

    // ─────────────────────────────────────────────
    // MARK: - HOST: Create Room
    // ─────────────────────────────────────────────
    func createRoom() {
        let number = String(format: "%05d", Int.random(in: 10000...99999))
        phase = .creatingRoom

        let roomId = "trending_\(number)"
        let data: [String: Any] = [
            "hostId":       currentPlayerId,
            "gameType":     "trending",
            "status":       "waiting",
            "createdAt":    FieldValue.serverTimestamp(),
            "currentIndex": 0,
            "totalTopics":  0,
            "topicOrder":   [Int]()
        ]

        db.collection("gameRooms").document(roomId).setData(data, merge: true) { [weak self] error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { self.phase = .error("فشل إنشاء الغرفة: \(error.localizedDescription)") }
                return
            }
            self.addSelfToRoom(roomId: roomId, isHost: true) {
                DispatchQueue.main.async {
                    self.room = TTRoom(
                        roomId: roomId, roomNumber: number,
                        hostId: self.currentPlayerId,
                        currentIndex: 0, topicOrder: [], totalTopics: 0,
                        status: "waiting"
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
        let roomId = "trending_\(trimmed)"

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
            let status = data["status"] as? String ?? ""
            guard status == "waiting" else {
                DispatchQueue.main.async { self.phase = .error("اللعبة بدأت بالفعل") }
                return
            }

            self.addSelfToRoom(roomId: roomId, isHost: false) {
                DispatchQueue.main.async {
                    self.room = TTRoom(
                        roomId: roomId, roomNumber: trimmed,
                        hostId: data["hostId"] as? String ?? "",
                        currentIndex: data["currentIndex"] as? Int ?? 0,
                        topicOrder: data["topicOrder"] as? [Int] ?? [],
                        totalTopics: data["totalTopics"] as? Int ?? 0,
                        status: "waiting"
                    )
                    self.phase = .lobby
                    self.attachListeners(roomId: roomId)
                }
            }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Start Game
    // Shuffles all topic indices, writes order to Firestore → all clients see same order
    // ─────────────────────────────────────────────
    func startGame() {
        guard isHost, canStart, let room else { return }

        let shuffled = Array(Array(0..<TTGameConfig.topics.count).shuffled().prefix(10))
        let total    = shuffled.count

        db.collection("gameRooms").document(room.roomId).updateData([
            "status":       "playing",
            "topicOrder":   shuffled,
            "totalTopics":  total,
            "currentIndex": 0
        ]) { error in
            if let error { print("❌ startGame: \(error)") }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: Next Topic
    // ─────────────────────────────────────────────
    func nextTopic() {
        guard isHost, let room else { return }
        let next = currentIndex + 1

        if next >= totalTopics {
            endGame()
            return
        }

        db.collection("gameRooms").document(room.roomId).updateData([
            "currentIndex": next
        ]) { error in
            if let error { print("❌ nextTopic: \(error)") }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - HOST: End Game
    // ─────────────────────────────────────────────
    func endGame() {
        guard isHost, let room else { return }
        db.collection("gameRooms").document(room.roomId).updateData([
            "status": "finished"
        ]) { error in
            if let error { print("❌ endGame: \(error)") }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - Leave Room
    // ─────────────────────────────────────────────
    func leaveRoom() {
        guard let room else { detachListeners(); phase = .idle; return }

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

        detachListeners()
        DispatchQueue.main.async {
            self.room    = nil
            self.players = []
            self.phase   = .idle
        }
    }

    func copyRoomNumber() { UIPasteboard.general.string = room?.roomNumber }

    // ─────────────────────────────────────────────
    // MARK: - Private: Add Self
    // ─────────────────────────────────────────────
    private func addSelfToRoom(roomId: String, isHost: Bool, completion: @escaping () -> Void) {
        let data: [String: Any] = [
            "name":     currentPlayerName,
            "joinedAt": FieldValue.serverTimestamp(),
            "isHost":   isHost
        ]
        db.collection("gameRooms").document(roomId)
            .collection("players").document(currentPlayerId)
            .setData(data, merge: true) { error in
                if let error { print("❌ addSelfToRoom: \(error)") }
                completion()
            }
    }

    // ─────────────────────────────────────────────
    // MARK: - Listeners
    // ─────────────────────────────────────────────
    private func attachListeners(roomId: String) {

        // Room listener — drives phase + topic index
        roomListener = db.collection("gameRooms").document(roomId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let data = snapshot?.data() else { return }

                let status     = data["status"]       as? String ?? "waiting"
                let idx        = data["currentIndex"] as? Int    ?? 0
                let total      = data["totalTopics"]  as? Int    ?? 0
                let order      = data["topicOrder"]   as? [Int]  ?? []

                DispatchQueue.main.async {
                    self.room?.currentIndex  = idx
                    self.room?.totalTopics   = total
                    self.room?.topicOrder    = order
                    self.room?.status        = status
                    self.currentIndex        = idx
                    self.totalTopics         = total
                    self.topicOrder          = order

                    switch status {
                    case "waiting":
                        if self.phase != .lobby    { self.phase = .lobby }
                    case "playing":
                        if self.phase != .playing  { self.phase = .playing }
                    case "finished":
                        if self.phase != .finished { self.phase = .finished }
                    default: break
                    }
                }
            }

        // Players listener
        playersListener = db.collection("gameRooms").document(roomId)
            .collection("players")
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let docs = snapshot?.documents else { return }

                let updated: [TTPlayer] = docs.compactMap { doc in
                    let d = doc.data()
                    guard let name = d["name"] as? String else { return nil }
                    return TTPlayer(
                        id:     doc.documentID,
                        name:   name,
                        isHost: d["isHost"] as? Bool ?? false
                    )
                }
                DispatchQueue.main.async {
                    self.players = updated
                    self.room?.playerCount = updated.count
                }
            }
    }

    private func detachListeners() {
        roomListener?.remove();    roomListener    = nil
        playersListener?.remove(); playersListener = nil
    }

    deinit { detachListeners() }
}
