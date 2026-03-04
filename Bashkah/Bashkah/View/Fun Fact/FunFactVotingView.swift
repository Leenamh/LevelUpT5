//
//  FunFactVotingView.swift
//  Bashkah
//
//  - 10-second voting timer ring (per fact)
//  - Answer reveal for 4 seconds with countdown, then auto-advance
//  - Leaderboard shows speed badge for tiebreaker winner
//

import SwiftUI

struct FunFactVotingView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var vm: FunFactViewModel
    var onExitToRoot: (() -> Void)? = nil

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color("Background"), Color("Background").opacity(0.95)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            switch vm.phase {
            case .finished: finishedContent
            default:        votingContent
            }
        }
        .navigationBarBackButtonHidden(true)
    }

    // ─────────────────────────────────────────────
    // MARK: - Voting Content
    // ─────────────────────────────────────────────
    private var votingContent: some View {
        VStack(spacing: 0) {
            topBar
            Spacer().frame(height: 12)
            factCardView
            Spacer().frame(height: 12)

            if vm.showingAnswer {
                answerRevealSection
                Spacer()
            } else {
                timerRingView
                    .padding(.vertical, 6)
                Spacer()
                playerButtonsView
                Spacer().frame(height: 40)
            }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - Timer Ring (10 sec countdown)
    // ─────────────────────────────────────────────
    private var timerRingView: some View {
        let total    = Double(FFGameConfig.votingSeconds)
        let left     = Double(vm.votingSecondsLeft)
        let progress = left / total
        let isUrgent = vm.votingSecondsLeft <= 3

        return ZStack {
            Circle()
                .stroke(Color("Orange").opacity(0.15), lineWidth: 5)
                .frame(width: 60, height: 60)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    isUrgent ? Color.red : Color("Orange"),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: vm.votingSecondsLeft)
                .frame(width: 60, height: 60)

            Text("\(vm.votingSecondsLeft)")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(isUrgent ? .red : Color("Orange"))
                .animation(.none, value: vm.votingSecondsLeft)
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - Top Bar
    // ─────────────────────────────────────────────
    private var topBar: some View {
        HStack {
            // My score
            if let me = vm.players.first(where: { $0.id == vm.currentPlayerId }) {
                HStack(spacing: 6) {
                    Image(systemName: "bitcoinsign.circle.fill")
                        .font(.system(size: 16)).foregroundColor(.yellow)
                    Text("\(me.score)")
                        .font(.system(size: 16, weight: .bold)).foregroundColor(.black)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Color.yellow.opacity(0.12)))
            }

            Spacer()

            // Round counter
            if vm.totalFacts > 0 {
                Text("\(vm.currentRoundIndex + 1)/\(vm.totalFacts)")
                    .font(.system(size: 15, weight: .bold)).foregroundColor(Color("Orange"))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(Color("Orange").opacity(0.12)))
            }

            Spacer()

            Button { vm.showExitAlert = true } label: {
                ZStack {
                    Circle()
                        .fill(LinearGradient(
                            colors: [Color.red.opacity(0.25), Color.red.opacity(0.1)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .frame(width: 44, height: 44)
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .foregroundColor(.red)
                        .font(.system(size: 18, weight: .bold))
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.top, 50).padding(.horizontal, 20)
        .alert("خروج من الغرفة", isPresented: $vm.showExitAlert) {
            Button("إلغاء", role: .cancel) {}
            Button("خروج", role: .destructive) {
                if let exit = onExitToRoot { exit() } else { vm.handleLeaveRoom(); dismiss() }
            }
        } message: {
            Text("هل أنت متأكد من الخروج من الغرفة؟")
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - Fact Card
    // ─────────────────────────────────────────────
    private var factCardView: some View {
        ZStack {
            Image("FactBack1")
                .resizable().aspectRatio(contentMode: .fit)
                .frame(width: 300)
                .shadow(color: Color("Orange").opacity(0.3), radius: 15, x: 0, y: 10)

            VStack(spacing: 0) {
                Spacer().frame(height: 80)

                if let fact = vm.currentFact {
                    Text(fact.text)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.black)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 50)
                        .frame(height: 220)
                } else {
                    ProgressView().tint(Color("Orange")).frame(height: 220)
                }

                Spacer().frame(height: 40)
            }
        }
    }

    // ─────────────────────────────────────────────
    // MARK: - Answer Reveal Section
    // Shows author + result + 4-second auto-advance countdown
    // ─────────────────────────────────────────────
    private var answerRevealSection: some View {
        VStack(spacing: 14) {
            if let fact = vm.currentFact {

                // Author reveal card
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(Color("Orange")).font(.system(size: 24))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("الإجابة الصحيحة:")
                            .font(.system(size: 13, weight: .medium)).foregroundColor(.gray)
                        Text(fact.authorName)
                            .font(.system(size: 20, weight: .bold)).foregroundColor(Color("Orange"))
                    }
                    Spacer()
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 18)
                        .fill(Color.white)
                        .shadow(color: Color("Orange").opacity(0.2), radius: 10, x: 0, y: 5)
                )
                .overlay(RoundedRectangle(cornerRadius: 18)
                    .stroke(Color("Orange").opacity(0.4), lineWidth: 1.5))
                .padding(.horizontal, 30)

                // Player's result
                if let voteId = vm.selectedVoteId {
                    HStack(spacing: 8) {
                        if voteId == fact.authorId {
                            Image(systemName: "bitcoinsign.circle.fill").foregroundColor(.yellow)
                            Text("+1 نقطة")
                                .font(.system(size: 18, weight: .bold)).foregroundColor(.green)
                        } else {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                            Text("إجابة خاطئة")
                                .font(.system(size: 18, weight: .bold)).foregroundColor(.red)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(Capsule().fill(
                        voteId == fact.authorId
                            ? Color.green.opacity(0.1)
                            : Color.red.opacity(0.1)
                    ))
                } else if fact.authorId == vm.currentPlayerId {
                    Text("هذه حقيقتك! 🎉")
                        .font(.system(size: 15)).foregroundColor(.gray)
                } else {
                    // Timeout — no vote submitted
                    HStack(spacing: 6) {
                        Image(systemName: "clock.fill").foregroundColor(.orange)
                        Text("انتهى الوقت")
                            .font(.system(size: 15, weight: .medium)).foregroundColor(.orange)
                    }
                }
            }

            // Auto-advance countdown pill
            autoAdvancePill
        }
        .padding(.top, 8)
    }

    // ─────────────────────────────────────────────
    // MARK: - Auto-Advance Countdown Pill (4 sec)
    // ─────────────────────────────────────────────
    private var autoAdvancePill: some View {
        let isLast = vm.currentRoundIndex + 1 >= vm.totalFacts

        return HStack(spacing: 8) {
            // Mini ring
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.4), lineWidth: 2)
                    .frame(width: 24, height: 24)
                Circle()
                    .trim(from: 0, to: Double(vm.revealSecondsLeft) / Double(FFGameConfig.revealSeconds))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: vm.revealSecondsLeft)
                    .frame(width: 24, height: 24)
                Text("\(vm.revealSecondsLeft)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white)
                    .animation(.none, value: vm.revealSecondsLeft)
            }

            Text(isLast ? "النتائج النهائية" : "السؤال التالي")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(
            Capsule()
                .fill(LinearGradient(
                    colors: [Color("Orange"), Color("Orange").opacity(0.8)],
                    startPoint: .leading, endPoint: .trailing
                ))
        )
        .shadow(color: Color("Orange").opacity(0.4), radius: 8, x: 0, y: 4)
    }

    // ─────────────────────────────────────────────
    // MARK: - Player Vote Buttons
    // ─────────────────────────────────────────────
    private var playerButtonsView: some View {
        let players   = vm.players
        let correctId = vm.currentFact?.authorId ?? ""
        let isAuthor  = vm.currentFact?.authorId == vm.currentPlayerId
        let canVote   = !vm.currentPlayerHasVoted && !isAuthor

        return VStack(spacing: 12) {
            if isAuthor {
                Text("هذه حقيقتك — انتظر تصويت الآخرين")
                    .font(.system(size: 14)).foregroundColor(.gray)
            } else if vm.currentPlayerHasVoted {
                Text("✓ تم التصويت — في انتظار بقية اللاعبين")
                    .font(.system(size: 14)).foregroundColor(.gray)
            } else {
                ForEach(0..<(players.count + 1) / 2, id: \.self) { row in
                    HStack(spacing: 12) {
                        let i1 = row * 2
                        let i2 = i1 + 1
                        if i1 < players.count {
                            voteButton(player: players[i1], correctId: correctId, canVote: canVote)
                        }
                        if i2 < players.count {
                            voteButton(player: players[i2], correctId: correctId, canVote: canVote)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 30)
    }

    private func voteButton(player: FFPlayer, correctId: String, canVote: Bool) -> some View {
        let isSelected  = vm.selectedVoteId == player.id
        let showCorrect = vm.showingAnswer && player.id == correctId

        return Button {
            guard canVote else { return }
            vm.castVote(forPlayerId: player.id)
        } label: {
            HStack(spacing: 8) {
                Text(player.name)
                    .font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                if showCorrect {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.white).font(.system(size: 18))
                }
            }
            .frame(width: 150, height: 52)
            .background(
                RoundedRectangle(cornerRadius: 26)
                    .fill(showCorrect
                          ? LinearGradient(colors: [Color("Orange"), Color("Orange").opacity(0.8)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                          : isSelected
                          ? LinearGradient(colors: [Color("Orange").opacity(0.7), Color("Orange").opacity(0.5)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                          : LinearGradient(colors: [Color.gray.opacity(0.45), Color.gray.opacity(0.3)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .shadow(color: showCorrect ? Color("Orange").opacity(0.4) : Color.gray.opacity(0.2),
                    radius: 8, x: 0, y: 4)
        }
        .disabled(!canVote)
    }

    // ─────────────────────────────────────────────
    // MARK: - Finished Content (Leaderboard)
    // ─────────────────────────────────────────────
    private var finishedContent: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer().frame(height: 60)

                if let winner = vm.finalResults.first {
                    VStack(spacing: 10) {
                        Text("🏆").font(.system(size: 70))
                        Text("الفائز!")
                            .font(.system(size: 18, weight: .medium)).foregroundColor(.gray)
                        Text(winner.name)
                            .font(.system(size: 32, weight: .bold)).foregroundColor(Color("Orange"))
                    }
                    .padding(.bottom, 10)
                } else {
                    Text("🎉").font(.system(size: 60))
                    Text("انتهت اللعبة!")
                        .font(.system(size: 28, weight: .bold)).foregroundColor(.black)
                }

                Text("الترتيب النهائي")
                    .font(.system(size: 15, weight: .medium)).foregroundColor(.gray)

                // Check if tiebreaker was applied (two players with same score at top)
                let tiebreaker = vm.finalResults.count >= 2
                    && vm.finalResults[0].score == vm.finalResults[1].score

                if tiebreaker {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill").foregroundColor(Color("Orange"))
                        Text("تم ترتيب التعادل حسب السرعة")
                            .font(.system(size: 12, weight: .medium)).foregroundColor(.gray)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .background(Capsule().fill(Color("Orange").opacity(0.08)))
                }

                VStack(spacing: 10) {
                    ForEach(vm.finalResults) { entry in
                        leaderboardRow(entry: entry)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 4)

                Spacer().frame(height: 20)

                Button {
                    if let exit = onExitToRoot { exit() } else { vm.leaveRoom(); dismiss() }
                } label: {
                    ZStack {
                        LinearGradient(
                            colors: [Color("Orange"), Color("Orange").opacity(0.8)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                        .frame(width: 280, height: 56).cornerRadius(28)
                        .shadow(color: Color("Orange").opacity(0.4), radius: 12, x: 0, y: 6)

                        Text("العودة للرئيسية")
                            .font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    }
                }
                .padding(.bottom, 60)
            }
        }
    }

    // MARK: - Leaderboard Row
    private func leaderboardRow(entry: FFPlayerScore) -> some View {
        let rank = entry.rank
        // Show speed badge only when tiebreaker could matter
        // (player has correct votes and is in top positions)
        let showSpeedBadge = entry.avgResponseTime > 0 && rank <= 3

        return HStack(spacing: 14) {
            Text(rank == 1 ? "🥇" : rank == 2 ? "🥈" : rank == 3 ? "🥉" : "\(rank)")
                .font(.system(size: rank <= 3 ? 26 : 16, weight: .bold))
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(.black)

                if showSpeedBadge {
                    let avgSec = entry.avgResponseTime / 1000.0
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9)).foregroundColor(Color("Orange"))
                        Text(String(format: "متوسط %.1f ث", avgSec))
                            .font(.system(size: 10)).foregroundColor(.gray)
                    }
                }
            }

            Spacer()

            HStack(spacing: 4) {
                Text("\(entry.score)")
                    .font(.system(size: 17, weight: .bold)).foregroundColor(Color("Orange"))
                Text("نقطة")
                    .font(.system(size: 13)).foregroundColor(.gray)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(rank == 1 ? Color("Orange").opacity(0.12) : Color.white.opacity(0.7))
                .shadow(color: .black.opacity(0.05), radius: 4)
        )
    }
}

#Preview {
    NavigationStack {
        FunFactVotingView(vm: FunFactViewModel())
    }
}
