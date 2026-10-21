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

/// The store's own mark, with a light travelling round its four blocks.
///
/// The geometry is the designer's, out of `Logo/Qstore SVG.svg` by way of
/// `MarkPath` - an earlier version of this traced an approximation by hand and
/// what it drew was recognisably a different logo. The Q, its tail and the bag's
/// handle are dimmed to a ghost so the eye goes to the blocks, which are the
/// only part that means anything here.
///
/// The blocks used to stand for the four publish stages, lighting one per stage.
/// Truthful, and it looked stuck: "Getting ready" covers the pull and the whole
/// build, so for most of a publish one block sat there breathing. Waiting needs
/// to look like something is moving, so the light now goes round continuously
/// and the stage is left to the words underneath, which say it better anyway.
struct PublishMark: View {
    var size: CGFloat = 120
    /// Off for the still copy in the success screen, which shows all four lit.
    var animated: Bool = true

    /// Seconds for the light to go once round all four blocks.
    private static let lap = 1.9
    /// Each block's place in the circuit. Blocks are stored in reading order
    /// (top-left, top-right, bottom-left, bottom-right); the light goes round
    /// clockwise, so the bottom row is visited right to left.
    private static let slot: [Double] = [0, 1, 3, 2]

    private let canvas: CGFloat = 120

    var body: some View {
        Group {
            if animated {
                TimelineView(.animation) { context in
                    mark(now: context.date)
                }
            } else {
                mark(now: .distantPast)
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
                    colors: [Theme.markGlow.opacity(1 + 0.30 * breath), .clear],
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
            BagInterior().fill(Theme.markBag)
            MarkShape(MarkPath.body).fill(Theme.markGhost)
            MarkShape(MarkPath.tail).fill(Theme.markGhost)
            MarkShape(MarkPath.handle).fill(Theme.markGhostStrong)
            MarkShape(MarkPath.studA).fill(Theme.markGhostStrong)
            MarkShape(MarkPath.studB).fill(Theme.markGhostStrong)
        }
    }

    private func block(_ index: Int, now: Date) -> some View {
        let shape = MarkShape(MarkPath.blocks[index])
        let fill = lit(index, now: now)
        return ZStack {
            shape.fill(Theme.markBlockIdle)
            shape.fill(Theme.accent).opacity(fill)
        }
        .shadow(color: Theme.accent.opacity(0.5 * fill), radius: 7)
        // The block the light is on swells very slightly. Small enough to read
        // as the light arriving rather than as the block moving.
        .scaleEffect(1 + 0.045 * fill * fill, anchor: MarkPath.blockAnchors[index])
    }

    /// How red a block is, right now: a light going round with a fading tail.
    ///
    /// A function of the clock and nothing else, so there is no animation state
    /// to get stuck and the loop has no seam - the block the light is leaving
    /// fades from exactly where the arriving one has just risen to.
    private func lit(_ index: Int, now: Date) -> Double {
        guard animated else { return 1 }
        let head = (now.timeIntervalSinceReferenceDate / Self.lap)
            .truncatingRemainder(dividingBy: 1) * 4
        var behind = head - Self.slot[index]
        if behind < 0 { behind += 4 }
        // Just passed: fade out over most of a lap, so two or three blocks are
        // always warm and the motion reads as one thing going round.
        if behind < 2.4 {
            let k = 1 - behind / 2.4
            return k * k
        }
        // About to arrive: rise, eased at both ends, into the head.
        if behind > 3.5 {
            let k = (behind - 3.5) / 0.5
            return k * k * (3 - 2 * k)
        }
        return 0
    }
}

/// The bag's inside, cut from the logo itself.
///
/// The logo draws the Q and the bag as one continuous contour - the outline
/// travels inward and back out - so there is no bag path to fill. This used to
/// be a rounded rectangle fitted by eye, and the bag's bottom-left corner is far
/// rounder than any rectangle: the fill showed as a pale slab sitting on the Q.
///
/// Now it is worked out from the real geometry: a disc that stays inside the
/// ring's outer edge, trimmed to the bag's bounds, with the Q and its tail taken
/// away. What is left is exactly the hole.
struct BagInterior: Shape {
    private static let hole: CGPath = {
        let unit = CGRect(origin: .zero, size: MarkPath.viewBox)
        let body = MarkPath.path(MarkPath.body, in: unit).cgPath
        let tail = MarkPath.path(MarkPath.tail, in: unit).cgPath
        // The ring's outer edge is a circle of about 322 round (344, 364).
        let disc = CGPath(ellipseIn: CGRect(x: 54, y: 74, width: 580, height: 580),
                          transform: nil)
        let bagBounds = CGPath(rect: CGRect(x: 140, y: 190, width: 405, height: 415),
                               transform: nil)
        return disc.intersection(bagBounds).subtracting(body).subtracting(tail)
    }()

    func path(in rect: CGRect) -> Path {
        let box = MarkPath.viewBox
        let scale = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.minX + (rect.width - box.width * scale) / 2
        let dy = rect.minY + (rect.height - box.height * scale) / 2
        return Path(Self.hole).applying(
            CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy))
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

    @State private var showLog = false

    private var stage: PublishStage { model.stage }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)

            PublishMark(size: 142)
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
        .background(Theme.wellFill,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
