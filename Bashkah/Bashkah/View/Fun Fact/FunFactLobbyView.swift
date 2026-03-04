//
//  FunFactLobbyView.swift
//  Bashkah
//
//  Mirrors UnpopularOpinionLobbyView exactly.
//  Fix #6 equivalent: single navigationDestination driven by one computed enum value,
//  preventing double-push when phase jumps directly from lobby → voting on rejoin.
//

import SwiftUI

// Single destination helper — mirrors LobbyDestination in Opinion game
private enum FFLobbyDestination {
    case writing
    case voting
}

struct FunFactLobbyView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var vm: FunFactViewModel
    var onExitToRoot: (() -> Void)? = nil

    private var activeDestination: FFLobbyDestination? {
        switch vm.phase {
        case .writing:                               return .writing
        case .voting, .showingAnswer, .finished:     return .voting
        default:                                     return nil
        }
    }

    var body: some View {
        ZStack {
            Color("Background").ignoresSafeArea()

            VStack(spacing: 0) {
                headerView
                    .padding(.top, 50)
                    .padding(.horizontal, 20)

                roomNumberCard
                    .padding(.top, 28)

                playersGrid
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomArea
                    .padding(.bottom, 40)
            }
        }
        .navigationBarBackButtonHidden(true)

        // Single combined destination — prevents double navigation push (Opinion fix #6)
        .navigationDestination(
            isPresented: Binding(
                get:  { activeDestination != nil },
                set:  { _ in }
            )
        ) {
            switch activeDestination {
            case .writing:
                FunFactWritingView(vm: vm, onExitToRoot: onExitToRoot)
            case .voting, .none:
                FunFactVotingView(vm: vm, onExitToRoot: onExitToRoot)
            }
        }
    }

    // MARK: - Header
    private var headerView: some View {
        HStack {
            Color.clear.frame(width: 44, height: 44)

            Spacer()

            Text("بانتظار اللاعبين")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(Color("FontColorBlack"))

            Spacer()

            Button {
                if let exit = onExitToRoot { exit() } else { vm.leaveRoom(); dismiss() }
            } label: {
                ZStack {
                    LinearGradient(
                        colors: [Color("Orange").opacity(0.3), Color("Orange").opacity(0.1)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    .frame(width: 44, height: 44).cornerRadius(22)

                    Image(systemName: "chevron.forward")
                        .foregroundColor(Color("Orange"))
                        .font(.system(size: 20, weight: .bold))
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight) 
    }

    // MARK: - Room Number Card
    private var roomNumberCard: some View {
        VStack(spacing: 6) {
            Text("رقم الغرفة")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Color("Orange").opacity(0.8))

            HStack(spacing: 12) {
                Text(vm.room?.roomNumber ?? "—")
                    .font(.system(size: 52, weight: .bold))
                    .foregroundColor(Color("FontColorBlack"))
                    .kerning(6)

                Button { vm.copyRoomNumber() } label: {
                    Image(systemName: "doc.on.doc")
                        .foregroundColor(Color("Orange"))
                        .font(.system(size: 18, weight: .semibold))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color("Orange").opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color("Orange").opacity(0.25), lineWidth: 1)
                )
        )
        .padding(.horizontal, 24)
    }

    // MARK: - Players Grid
    private var playersGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 16),
            GridItem(.flexible(), spacing: 16),
            GridItem(.flexible(), spacing: 16)
        ]

        return ScrollView {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(vm.players) { player in
                    playerCard(player: player)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 20)

        }
    }

    private func playerCard(player: FFPlayer) -> some View {
        VStack(spacing: 6) {
            Image("FunFact")
                .resizable().scaledToFit()
                .frame(width: 90, height: 90)
                .shadow(color: Color("Orange").opacity(0.2), radius: 6, x: 0, y: 3)

            Text(player.name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color("FontColorBlack"))
                .lineLimit(1).frame(maxWidth: 80)

            if player.isHost {
                Text("مضيف")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Color("Orange"))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color("Orange").opacity(0.15))
                    .cornerRadius(6)
            }
        }
    }

    // MARK: - Bottom Area
    @ViewBuilder
    private var bottomArea: some View {
        VStack(spacing: 14) {
            if vm.isHost {
                if vm.players.count < 2 {
                    Text("يجب أن يكون هناك لاعبان على الأقل")
                        .font(.system(size: 13)).foregroundColor(.gray)
                }

                Button { vm.startWritingPhase() } label: {
                    ZStack {
                        LinearGradient(
                            colors: vm.players.count >= 2
                                ? [Color("Orange"), Color("Orange").opacity(0.8)]
                                : [Color.gray.opacity(0.4), Color.gray.opacity(0.3)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                        .frame(maxWidth: .infinity).frame(height: 56).cornerRadius(28)
                        .shadow(
                            color: vm.players.count >= 2 ? Color("Orange").opacity(0.4) : .clear,
                            radius: 12, x: 0, y: 6
                        )

                        HStack(spacing: 10) {
                            Image(systemName: "pencil")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(vm.players.count >= 2 ? .white : .white.opacity(0.4))
                            Text("ابدأ الكتابة")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(vm.players.count >= 2 ? .white : .white.opacity(0.4))
                        }
                    }
                }
                .disabled(vm.players.count < 2)
                .padding(.horizontal, 24)

            } else {
                Text("في انتظار المضيف لبدء اللعبة")
                    .font(.system(size: 13)).foregroundColor(.gray)
            }
        }
    }
}

#Preview {
    NavigationStack {
        FunFactLobbyView(vm: FunFactViewModel())
    }
}
