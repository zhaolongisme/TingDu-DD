import SwiftUI

struct ChapterListView: View {
    @ObservedObject var model: ReaderModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(model.chapters.enumerated()), id: \.offset) { index, chapter in
                    Button {
                        model.goToChapter(index)
                        dismiss()
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 32, alignment: .trailing)

                            Text(chapter.title)
                                .foregroundStyle(index == model.currentChapterIndex ? Color.accentColor : Color.primary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)

                            Spacer(minLength: 8)

                            if index == model.currentChapterIndex {
                                Image(systemName: "speaker.wave.2.fill")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.top, 3)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }
}
