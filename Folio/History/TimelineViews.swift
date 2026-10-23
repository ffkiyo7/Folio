import SwiftUI

/// The timeline card's body (Timeline board): the versions on a rail, newest first. The first one is the file as it
/// is now, which the others are compared against; picking it again goes back to the document.
struct VersionList: View {
    let timeline: Timeline

    var body: some View {
        if timeline.loading {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        } else if timeline.versions.count < 2 {
            VStack(spacing: 4) {
                Text("还没有更早的版本")
                    .font(.system(size: 12, weight: .semibold))
                Text(timeline.source == .git ? "这个文件只有一个提交。" : "Folio 看到文件改动时会保存快照，之后可以在这里对比。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(timeline.versions.enumerated()), id: \.element.id) { index, version in
                    VersionRow(version: version, selected: version.id == timeline.selectedID,
                               first: index == 0, last: index == timeline.versions.count - 1,
                               canPick: !version.isCurrent || timeline.showingDiff) {
                        timeline.select(version)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("历史版本")
        }
    }
}

/// Where the history comes from, in the card's title row.
struct TimelineSourceChip: View {
    let source: Timeline.Source

    var body: some View {
        Label(source == .git ? "Git" : "本地快照", systemImage: source == .git ? "arrow.triangle.branch" : "clock")
            .labelStyle(ChipLabelStyle())
    }
}

private struct VersionRow: View {
    let version: Timeline.Version
    let selected: Bool
    let first: Bool
    let last: Bool
    /// The current version only while a diff shows: it goes back to the document.
    let canPick: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(Color(nsColor: Palette.separator))
                    .frame(width: 1.5)
                    .padding(.top, first ? 13 : 0)
                    .frame(maxHeight: last ? 13 : .infinity, alignment: .top)
                Circle()
                    .fill(version.isCurrent || selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(nsColor: .tertiaryLabelColor)))
                    .frame(width: 9, height: 9)
                    .background(Circle().stroke(.tint.opacity(selected ? 0.3 : 0), lineWidth: 4))
                    .padding(.top, 4)
            }
            .frame(width: 10)
            .frame(maxHeight: .infinity, alignment: .top)
            VStack(alignment: .leading, spacing: 3) {
                Text(version.title)
                    .font(.system(size: 13, weight: version.isCurrent ? .semibold : .regular))
                    .lineLimit(2)
                HStack(spacing: 8) {
                    if !version.tag.isEmpty {
                        Text(version.tag).font(.system(size: 11, design: .monospaced))
                    }
                    Text(version.time)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(Color.clear))
        )
        .contentShape(Rectangle())
        .onTapGesture { if canPick { action() } }
        .help(version.isCurrent && canPick ? "回到文档" : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : canPick ? .isButton : [])
    }
}

private struct ChipLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 9, weight: .semibold))
            configuration.title
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Capsule().fill(Color(nsColor: Palette.fieldFill)))
    }
}

/// Above a pane that shows a timeline diff: which version against now, the line counts, 合并 / 并排, and × back to
/// the document.
struct DiffBar: View {
    @Bindable var timeline: Timeline

    var body: some View {
        HStack(spacing: 12) {
            Text(timeline.compareLabel)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Text("+\(timeline.added)").foregroundStyle(Color(nsColor: Palette.added))
                Text("−\(timeline.removed)").foregroundStyle(Color(nsColor: Palette.removed))
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("新增 \(timeline.added) 行，删除 \(timeline.removed) 行")
            Picker("差异显示方式", selection: $timeline.layout) {
                ForEach(Timeline.Layout.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button { timeline.closeDiff() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("回到文档")
            .accessibilityLabel("回到文档")
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(nsColor: Palette.separator)).frame(height: 0.5)
        }
    }
}

/// Above two panes (Compare board): 标出差异, how many lines differ, 对调左右.
struct CompareBar: View {
    let model: ReaderModel

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { model.markDifferences }, set: { model.setMarkDifferences($0) })) {
                Text("标出差异")
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(!model.canMarkDifferences && !model.markDifferences)
            if model.comparing {
                Text(model.differenceCount == 0 ? "没有不同" : "\(model.differenceCount) 处不同")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            Button { model.swapPanes() } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 30, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("对调左右")
            .accessibilityLabel("对调左右")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .frame(height: 34)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(nsColor: Palette.separator)).frame(height: 0.5)
        }
    }
}
