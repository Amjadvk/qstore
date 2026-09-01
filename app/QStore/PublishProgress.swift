import SwiftUI

/// What a publish is doing, drawn as the store's own mark.
///
/// Publishing takes a minute or two of git, codesign and a deploy, and what it
/// showed for that minute was a scrolling terminal log - accurate, and the wrong
/// thing to hand someone who is only waiting. The mark's four blocks are already
/// four of something, so they became the four things a publish does: they light
/// in turn, the one in progress breathes, and the log moves behind a disclosure
/// for the times it is actually wanted.
///
/// Nothing here spins. A spinner says "unknown", and this is not unknown - the
/// CLI announces every stage it reaches, so the animation can tell the truth
/// about where the publish has got to.
enum PublishStage: Int, CaseIterable {
    case preparing, packaging, publishing, live

    var title: String {
        switch self {
        case .preparing:  return "Getting ready"
        case .packaging:  return "Signing and packaging"
        case .publishing: return "Publishing to the store"
        case .live:       return "Going live"
        }
    }

    var detail: String {
        switch self {
        case .preparing:
            return "Updating the store tools and checking the app over."
        case .packaging:
            return "Sealing the app so macOS opens it without a warning."
        case .publishing:
            return "Recording the release and pushing it to the store."
        case .live:
            return "Waiting for the download to answer from the store."
        }
    }

    /// Which stage a run has reached, read from what the CLI has printed so far.
    ///
    /// Matched against the whole log rather than the newest chunk: output arrives
    /// in whatever sizes the pipe hands over, and a marker split across two reads
    /// would otherwise be missed.
    static func reached(in log: String) -> PublishStage {
        let text = log.lowercased()
        func any(_ needles: [String]) -> Bool {
            needles.contains { text.contains($0) }
        }
        // Every marker here is a phrase only the store's own tools print. The
        // git pull that runs first puts its output in the same log, and commit
        // subjects in this repo say things like "Sign newly published releases"
        // - close enough to trip a looser match on "published".
        if any(["deploying", "deployed", "waiting for the release"]) {
            return .live
        }
        if any(["publishing to the store", "pushed to "]) {
            return .publishing
        }
        if any(["archived ->", "ad-hoc signed", "sha256 ", "registered in registry",
                "eddsa-signed"]) {
            return .packaging
        }
        return .preparing
    }
}

/// The store's own mark, with its four blocks lighting one at a time.
///
/// The geometry is the designer's, out of `Logo/Qstore SVG.svg` by way of
/// `MarkPath` - an earlier version of this traced an approximation by hand and
/// what it drew was recognisably a different logo. The Q, its tail and the bag's
/// handle are dimmed to a ghost so the eye goes to the blocks, which are the
/// only part that means anything here.
struct PublishMark: View {
    /// How many blocks are finished. The block at this index is the one in
    /// progress; 4 means everything is done.
    var completed: Int
    /// When `completed` last changed, so the hand-off between two blocks can be
    /// eased instead of snapping.
    var changedAt: Date
    var size: CGFloat = 120
    /// Off for the still copy in the success screen.
    var animated: Bool = true

    private let canvas: CGFloat = 120

    var body: some View {
        Group {
            if animated {
                TimelineView(.animation) { context in
                    mark(now: context.date)
                }
            } else {
                mark(now: changedAt)
            }
        }
        .frame(width: size, height: size)
    }

    private func mark(now: Date) -> some View {
        let t = now.timeIntervalSinceReferenceDate
        let breath = animated ? sin(t * 2 * .pi / 4.2) : 0
        return ZStack {
            Circle()
                .fill(RadialGradient(
                    colors: [Theme.accent.opacity(0.20 + 0.06 * breath), .clear],
                    center: .center, startRadius: 4, endRadius: canvas * 0.62))
                .frame(width: canvas * 1.5, height: canvas * 1.5)

            // The glow is wider than the mark, and a ZStack takes its
            // coordinate space from its largest child - so without a box of its
            // own the logo would be laid out against the glow's square.
            ZStack {
                ghost
                ForEach(MarkPath.blocks.indices, id: \.self) { i in
                    block(i, now: now)
                }
            }
            .frame(width: canvas, height: canvas)
        }
        .frame(width: canvas, height: canvas)
        .scaleEffect((size / canvas) * (1 + 0.012 * breath))
    }

    /// Everything that is not a block: the Q, its tail, the handle and studs.
    private var ghost: some View {
        ZStack {
            // The bag is a hole in the Q rather than a shape of its own, so
            // against a dark window it read as a void and the mark came out
            // looking like a negative of itself. This lifts the interior just
            // enough to be a bag, while staying darker than the Q so the
            // outline between them keeps its edge.
            BagInterior().fill(Color.white.opacity(0.07))
            MarkShape(MarkPath.body).fill(Color.white.opacity(0.17))
            MarkShape(MarkPath.tail).fill(Color.white.opacity(0.17))
            MarkShape(MarkPath.handle).fill(Color.white.opacity(0.30))
            MarkShape(MarkPath.studA).fill(Color.white.opacity(0.30))
            MarkShape(MarkPath.studB).fill(Color.white.opacity(0.30))
        }
    }

    private func block(_ index: Int, now: Date) -> some View {
        let shape = MarkShape(MarkPath.blocks[index])
        let ease = settle(now: now)
        let fill = lit(index, now: now, ease: ease)
        // A finished block gives one small nudge outward and comes back. It is
        // the only motion in here that is not a slow fade, which is what makes
        // the moment register at all.
        let pop = index == completed - 1 ? 0.06 * sin(.pi * ease) : 0
        return ZStack {
            shape.fill(Color.white.opacity(0.13))
            shape.fill(Theme.accent).opacity(fill)
        }
        .shadow(color: Theme.accent.opacity(0.55 * fill), radius: 7)
        .scaleEffect(1 + pop, anchor: MarkPath.blockAnchors[index])
    }

    /// 0 → 1 across the half-second after a stage changes, smoothed at both ends.
    private func settle(now: Date) -> Double {
        guard animated else { return 1 }
        let k = min(1, max(0, now.timeIntervalSince(changedAt) / 0.55))
        return k * k * (3 - 2 * k)
    }

    /// How red a block is, right now.
    ///
    /// Everything is a function of the clock rather than of stored animation
    /// state, so a stage arriving mid-breath cannot leave a repeating animation
    /// running on a block that has already finished.
    private func lit(_ index: Int, now: Date, ease: Double) -> Double {
        if index < completed - 1 { return 1 }
        if index == completed - 1 { return mix(pulse(at: changedAt), 1, ease) }
        if index == completed { return mix(0, pulse(at: now), ease) }
        return 0
    }

    private func pulse(at date: Date) -> Double {
        guard animated else { return 1 }
        let t = date.timeIntervalSinceReferenceDate
        return 0.34 + 0.66 * (0.5 + 0.5 * sin(t * 2 * .pi / 1.9))
    }

    private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double {
        a + (b - a) * k
    }
}

/// The bag's inside, approximated.
///
/// The logo draws the Q and the bag as one continuous contour - the outline
/// travels inward and back out - so there is no separate path to fill. This is
/// a rounded rect matched to that interior and inset a little, which cannot
/// spill past the outline surrounding it.
struct BagInterior: Shape {
    func path(in rect: CGRect) -> Path {
        let box = MarkPath.viewBox
        let scale = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.minX + (rect.width - box.width * scale) / 2
        let dy = rect.minY + (rect.height - box.height * scale) / 2
        let inside = CGRect(x: dx + 152 * scale, y: dy + 204 * scale,
                            width: 382 * scale, height: 388 * scale)
        return Path(roundedRect: inside, cornerRadius: 50 * scale,
                    style: .continuous)
    }
}

/// One path out of the logo, drawn to fill whatever it is given.
struct MarkShape: Shape {
    let d: String
    init(_ d: String) { self.d = d }
    func path(in rect: CGRect) -> Path { MarkPath.path(d, in: rect) }
}

/// The whole waiting screen: the mark, where the publish has got to, and the log
/// tucked away.
struct PublishingView: View {
    @ObservedObject var model: PublishModel
    /// "Workie Talkie 2.1" - what is being published, so the screen is about the
    /// app rather than about the machinery.
    let subject: String

    /// Out, then in - not both at once.
    ///
    /// A plain .opacity transition fades the old line out while the new one
    /// fades in over the top of it, and for half a second the screen shows two
    /// overlapping sentences. The delay on the insertion is what stops that.
    private static let swap = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeIn(duration: 0.3).delay(0.22)),
        removal: .opacity.animation(.easeOut(duration: 0.2)))

    @State private var changedAt = Date()
    @State private var showLog = false

    private var stage: PublishStage { model.stage }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)

            PublishMark(completed: stage.rawValue, changedAt: changedAt, size: 142)
                .frame(height: 150)

            VStack(spacing: 7) {
                Text(stage.title)
                    .font(.system(size: 16, weight: .semibold))
                    .id(stage)
                    .transition(Self.swap)
                    .frame(height: 20)
                Text(stage.detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                    .id(stage)
                    .transition(Self.swap)
                    // Fixed, so a stage whose line wraps does not shove
                    // everything below it down mid-publish.
                    .frame(height: 34)
                if !subject.isEmpty {
                    Text(subject)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.top, 22)
            .animation(.default, value: stage)

            Spacer(minLength: 20)

            // Deliberately last and deliberately shut. Someone waiting does not
            // want it; someone debugging knows to look.
            DisclosureGroup(isExpanded: $showLog) {
                PublishLog(text: model.log)
                    .padding(.top, 6)
            } label: {
                Text("Details")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { changedAt = Date() }
        .onChange(of: model.stage) { _ in changedAt = Date() }
    }
}

/// The raw CLI output, shown where it is asked for.
struct PublishLog: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "Starting…" : text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .frame(height: 150)
        .background(Color.black.opacity(0.22),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
