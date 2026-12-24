import SwiftUI

/// The plan being built, as blocks that fall into place.
struct BuildingScreen: View {
    let coach: Coach
    @State private var pace = Pace()
    @Environment(\.dynamicTypeSize) private var size

    private var isWorking: Bool { coach.activity != .waiting }
    private var line: String { coach.progress.line }

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                VStack(spacing: 28) {
                    FallingBlocks(share: pace.shown, isWorking: isWorking)
                        .frame(maxWidth: size.isAccessibilitySize ? 190 : 300)
                        .accessibilityElement()
                        .accessibilityLabel("Progress")
                        .accessibilityValue("\(Int(pace.shown * 100)) percent")
                    if isWorking || coach.isDone { doing }
                    TroubleCard(coach: coach)
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: screen.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.page)
        .foregroundStyle(Color.ink)
        .task(id: "\(isWorking) \(coach.isDone)") {
            if coach.isDone { return pace.tick(toward: 1) }
            if !isWorking { return pace.rest(at: coach.progress.share) }
            // After going on, and after a tap on an early draft, it starts where it is.
            while isWorking, !Task.isCancelled {
                pace.tick(toward: coach.progress.share)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        .onChange(of: line, initial: true) {
            if isWorking { AccessibilityNotification.Announcement(line).post() }
        }
    }

    private var doing: some View {
        VStack(spacing: 8) {
            Text(line)
                .font(.title3.weight(.semibold))
                .id(line)
                .transition(.opacity)
            Text("Keep Paicer open until it's done.")
                .font(.subheadline).foregroundStyle(Color.muted)
        }
        .multilineTextAlignment(.center)
        .animation(.easeInOut(duration: 0.3), value: line)
    }
}

/// The blocks form the shape of a plan: it grows, eases and grows again, then tapers.
/// They are no chart, so none of them stands for a week or a workout.
struct FallingBlocks: View {
    let share: Double
    let isWorking: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Block: Identifiable {
        let id, column, row: Int
        let color: Color
    }

    private static let heights = [2, 3, 4, 3, 5, 6, 4, 3, 1]
    private static let rows = heights.max()! + 1
    private static let gap = 0.17
    private static let colors = [Color.brand, .data, .sand]

    /// In the order they fall: from left to right, but not one column after the other.
    private static let blocks: [Block] = heights.enumerated()
        .flatMap { column, height in (0..<height).map { (column: column, row: $0) } }
        .sorted { turn($0.column, $0.row) < turn($1.column, $1.row) }
        .enumerated()
        .map { index, place in
            let color = colors[(place.column * 2 + place.row * place.row + place.row) % colors.count]
            return Block(id: index, column: place.column, row: place.row, color: color)
        }

    private static func turn(_ column: Int, _ row: Int) -> Double {
        Double(column) + Double(row) * 0.8 + Double((column * 7 + row * 3) % 5) * 0.3
    }

    /// How many blocks lie in their place.
    private var count: Int { share >= 1 ? Self.blocks.count : Int(share * Double(Self.blocks.count)) }

    var body: some View {
        GeometryReader { space in
            let columns = Double(Self.heights.count)
            let side = space.size.width / (columns + (columns - 1) * Self.gap)
            let step = side * (1 + Self.gap)
            let place = { (block: Block) in
                CGPoint(
                    x: Double(block.column) * step + side / 2,
                    y: space.size.height - Double(block.row) * step - side / 2)
            }
            let shape = RoundedRectangle(cornerRadius: side * 0.25)
            ForEach(Self.blocks) { block in
                shape.fill(Color.raised).frame(width: side, height: side).position(place(block))
            }
            ForEach(Self.blocks) { block in
                FallingBlock(
                    state: block.id < count ? .down : block.id == count && isWorking ? .next : .waiting,
                    height: place(block).y - side / 2, side: side,
                    // Several at once come one after the other.
                    delay: Double(block.id % 8) * 0.04, isStill: reduceMotion
                ) { shape.fill(block.color) }
                .position(place(block))
            }
        }
        .aspectRatio(Double(Self.heights.count) / Double(Self.rows), contentMode: .fit)
    }
}

private struct FallingBlock<Shape: View>: View {
    enum State { case waiting, next, down }
    let state: State
    /// From the top to its place.
    let height, side, delay: Double
    let isStill: Bool
    @ViewBuilder let shape: Shape

    var body: some View {
        shape
            .frame(width: side, height: side)
            // The next one floats above its place, which shows that something is going on.
            .offset(y: state == .next && !isStill ? side * 0.2 : 0)
            .animation(
                state == .next ? .easeInOut(duration: 0.8).repeatForever() : .default, value: state)
            .offset(y: state == .down || isStill ? 0 : -height)
            .animation(state == .down && !isStill ? .fall.delay(delay) : nil, value: state)
            .opacity(state == .down || state == .next && !isStill ? 1 : 0)
            .animation(.easeOut(duration: 0.25), value: state)
    }
}

private extension Animation {
    static let fall = Animation(Fall())
}

/// Falls faster and faster, and bounces once.
private struct Fall: CustomAnimation {
    private static let duration = 0.6

    func animate<V: VectorArithmetic>(
        value: V, time: TimeInterval, context: inout AnimationContext<V>
    ) -> V? {
        let time = time / Self.duration
        guard time < 1 else { return nil }
        let down = 0.55
        if time < down { return value.scaled(by: pow(time / down, 2)) }
        let bounce = (time - down) / (1 - down)
        return value.scaled(by: 1 - 0.12 * sin(.pi * bounce) * (1 - bounce / 2))
    }
}
