//
//  TrendingTopicStartView.swift
//  Bashkah
//

import SwiftUI

struct TrendingTopicStartView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm = TrendingTopicViewModel()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color("Background"), Color("Background").opacity(0.95)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                backButton
                Spacer()
                logoView
                Spacer().frame(height: 150)
                actionButtons
                Spacer().frame(height: 60)
            }
        }
        .navigationBarBackButtonHidden(true)

        // Host flow → Lobby
        .navigationDestination(
            isPresented: Binding(
                get:  { vm.phase == .lobby || vm.phase == .playing || vm.phase == .finished },
                set:  { if !$0 { vm.leaveRoom() } }
            )
        ) {
            TrendingTopicLobbyView(vm: vm)
        }
    }

    // MARK: - Back Button
    private var backButton: some View {
        HStack {
            Spacer()
            Button { dismiss() } label: {
                ZStack {
                    LinearGradient(
                        colors: [Color("DarkBlue").opacity(0.3), Color("DarkBlue").opacity(0.1)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    .frame(width: 40, height: 40).cornerRadius(20)
                    Image(systemName: "chevron.forward")
                        .foregroundColor(Color("DarkBlue"))
                        .font(.system(size: 18, weight: .bold))
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight) 
        .padding(.horizontal, 20).padding(.top, 50)
    }

    // MARK: - Logo
    private var logoView: some View {
        Image("TrendingTopicsPage")
            .resizable().aspectRatio(contentMode: .fit)
            .frame(width: 269, height: 269)
            .shadow(color: Color("DarkBlue").opacity(0.3), radius: 20, x: 0, y: 10)
    }

    // MARK: - Action Buttons
    private var actionButtons: some View {
        VStack(spacing: 18) {
            Button {
                vm.createRoom()
            } label: {
                ZStack {
                    if vm.phase == .creatingRoom {
                        LinearGradient(
                            colors: [Color("DarkBlue").opacity(0.6), Color("DarkBlue").opacity(0.4)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                        .frame(width: 320, height: 58).cornerRadius(29)
                        ProgressView().tint(.white)
                    } else {
                        gradientButton(title: "إنشاء غرفة جديدة")
                    }
                }
            }
            .disabled(vm.phase == .creatingRoom)

            if case .error(let msg) = vm.phase {
                Text(msg).font(.system(size: 14)).foregroundColor(.red)
            }

            NavigationLink(destination: TrendingTopicJoinView()) {
                gradientButton(title: "الانضمام لغرفة")
            }
        }
    }

    private func gradientButton(title: String) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color("DarkBlue"), Color("DarkBlue").opacity(0.8)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .frame(width: 320, height: 58).cornerRadius(29)
            .shadow(color: Color("DarkBlue").opacity(0.5), radius: 15, x: 0, y: 8)
            Text(title)
                .font(.system(size: 18, weight: .bold)).foregroundColor(.white)
        }
    }
}

#Preview {
    NavigationStack { TrendingTopicStartView() }
}
