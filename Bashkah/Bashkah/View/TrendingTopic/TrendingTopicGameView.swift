//
//  TrendingTopicGameView.swift
//  Bashkah
//

import SwiftUI

struct TrendingTopicGameView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var vm: TrendingTopicViewModel

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color("Background"), Color("DarkBlue").opacity(0.05)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            if vm.phase == .finished {
                finishedView
            } else {
                gameContent
            }
        }
        .navigationBarBackButtonHidden(true)
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: - Game Content
    private var gameContent: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            topicCard
            Spacer()
            bottomBar
            Spacer().frame(height: 60)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Top Bar
    private var topBar: some View {
        HStack {
            Button {
                vm.leaveRoom()
                dismiss()
            } label: {
                ZStack {
                    Circle()
                        .fill(LinearGradient(
                            colors: [Color("DarkBlue").opacity(0.25), Color("DarkBlue").opacity(0.1)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .frame(width: 44, height: 44)

                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .foregroundColor(Color("DarkBlue"))
                        .font(.system(size: 18, weight: .bold))
                }
            }

            Spacer()

            // Round counter
            if vm.totalTopics > 0 {
                Text("\(vm.currentIndex + 1)/\(vm.totalTopics)")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color("DarkBlue"))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(Color("DarkBlue").opacity(0.12)))
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.top, 20).padding(.bottom, 20)
    }

    // MARK: - Topic Card
    private var topicCard: some View {
        ZStack {
            Image("TrendingTopicsBack1")
                .resizable().scaledToFit()
                .frame(width: 283, height: 468)
                .shadow(color: Color("DarkBlue").opacity(0.3), radius: 20, x: 0, y: 10)

            Text(vm.currentTopic)
                .font(.system(size: 26, weight: .black))
                .multilineTextAlignment(.center)
                .foregroundStyle(.black)
                .padding(.horizontal, 70)
        }
        .id(vm.currentIndex)
    }

    // MARK: - Bottom Bar
    private var bottomBar: some View {
        Group {
            if vm.isHost {
                Button {
                    vm.nextTopic()
                } label: {
                    HStack(spacing: 10) {
                        Text(vm.isLastTopic ? "إنهاء اللعبة" : "التالي")
                            .font(.system(size: 18, weight: .bold))
                        if !vm.isLastTopic {
                            Image(systemName: "arrow.left.circle.fill")
                                .font(.system(size: 22))
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 22))
                        }
                    }
                    .foregroundColor(.white)
                    .frame(width: 280, height: 58)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 29)
                                .fill(LinearGradient(
                                    colors: [Color("DarkBlue"), Color("DarkBlue").opacity(0.8)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                ))
                            RoundedRectangle(cornerRadius: 29)
                                .fill(LinearGradient(
                                    colors: [Color.white.opacity(0.3), Color.clear],
                                    startPoint: .topLeading, endPoint: .center
                                ))
                        }
                    )
                    .shadow(color: Color("DarkBlue").opacity(0.4), radius: 15, x: 0, y: 8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 29)
                            .stroke(Color.white.opacity(0.3), lineWidth: 1)
                    )
                }
            } else {
                // Non-host: waiting indicator
                Text("في انتظار المضيف...")
                    .font(.system(size: 14)).foregroundColor(.gray)
                    .frame(height: 58)
            }
        }
    }

    // MARK: - Finished View
    private var finishedView: some View {
        VStack(spacing: 30) {
            Spacer()

            Image("TrendingTopicsFront")
                .resizable().scaledToFit()
                .frame(width: 160, height: 260)
                .rotationEffect(.degrees(-8))
                .shadow(color: Color("DarkBlue").opacity(0.3), radius: 20, x: 0, y: 10)

            Text("🎉")
                .font(.system(size: 60))

            Text("انتهت الجلسة!")
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(Color("FontColorBlack"))

            Text("تمت مناقشة \(vm.totalTopics) موضوع")
                .font(.system(size: 16)).foregroundColor(.gray)

            Spacer()

            Button {
                vm.leaveRoom()
                dismiss()
            } label: {
                ZStack {
                    LinearGradient(
                        colors: [Color("DarkBlue"), Color("DarkBlue").opacity(0.8)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    .frame(width: 280, height: 56).cornerRadius(28)
                    .shadow(color: Color("DarkBlue").opacity(0.4), radius: 12, x: 0, y: 6)

                    Text("العودة للرئيسية")
                        .font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                }
            }
            .padding(.bottom, 60)
        }
        .padding(.horizontal, 22)
    }
}

#Preview {
    NavigationStack {
        TrendingTopicGameView(vm: TrendingTopicViewModel())
    }
}
