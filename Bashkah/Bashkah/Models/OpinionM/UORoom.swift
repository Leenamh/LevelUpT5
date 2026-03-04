//
//  UORoom.swift
//  Bashkah
//
//  Created by lona on 12/09/1447 AH.
//


//
//  UnpopularOpinionModel.swift
//  Bashkah
//

import Foundation

// MARK: - Room
struct UORoom {
    let roomId: String
    let roomNumber: String
    let hostId: String
    var status: UORoomStatus
    var playerCount: Int
    var currentRound: Int
    var currentTurn: String
    var currentOpinionIndex: Int
}

// MARK: - Room Status
enum UORoomStatus: String {
    case waiting  = "waiting"
    case writing  = "writing"
    case voting   = "voting"
    case results  = "results"
    case finished = "finished"
}

// MARK: - Player
struct UOPlayer: Identifiable, Hashable {
    let id: String
    let name: String
    var score: Int
    var isReady: Bool
    var isHost: Bool
    var opinions: [String]
    var hasSubmittedOpinions: Bool
}

// MARK: - Opinion Card
struct UOOpinionCard: Identifiable {
    let id: String          // player ID who wrote it
    let authorName: String
    let opinion: String
    var agreeCount: Int
    var disagreeCount: Int
    var voterIds: [String]  // players who already voted
}
