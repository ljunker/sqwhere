// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import SqwhereCore
import SwiftUI

/// The dance floor from above, with the caller at the bottom.
struct SquareView: View {
    let session: Session

    var body: some View {
        TimelineView(.animation(paused: !session.isDancing)) { context in
            // The context's date stands still while paused, but calls start at the real time.
            let now = max(context.date.timeIntervalSinceReferenceDate, session.isDancing ? 0 : Session.now)
            let poses = session.timeline.poses(at: now)
            let handholds = session.timeline.handholds(at: now)
            ZStack(alignment: .top) {
                Canvas { canvas, size in
                    draw(poses, handholds, on: canvas, size: size)
                }
                Text(session.timeline.title(at: now))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding([.top, .horizontal], 20)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .accessibilityElement()
        .accessibilityLabel("Square")
        .accessibilityValue(session.formation)
    }

    private func draw(_ poses: [Pose], _ handholds: [(hold: Handhold, strength: Double)], on canvas: GraphicsContext, size: CGSize) {
        guard poses.count == session.dancers.count else { return }

        // Zoom out when the formation gets longer than usual.
        let reach = poses.map { max(abs($0.position.x), abs($0.position.y)) }.max() ?? 0
        let unit = min(size.width, size.height - 60) / (2 * max(3, reach + 0.7))
        let center = CGPoint(x: size.width / 2, y: size.height / 2 + 10)

        canvas.draw(Text("Caller").font(.callout).foregroundStyle(.secondary),
                    at: CGPoint(x: center.x, y: size.height - 16))
        for (hold, strength) in handholds {
            draw(arms(of: hold, poses, center, unit), strength, on: canvas, unit: unit)
        }
        for (dancer, pose) in zip(session.dancers, poses) {
            var canvas = canvas
            canvas.translateBy(x: center.x + pose.position.x * unit, y: center.y - pose.position.y * unit)
            draw(dancer, facing: pose.facing, on: canvas, size: Self.dancerSize * unit)
        }
        // On top, because dancers who turn each other are so close that they cover their arms.
        for (hold, strength) in handholds {
            let hand = arms(of: hold, poses, center, unit).hand, radius = 0.075 * unit * strength
            let circle = Path(ellipseIn: CGRect(x: hand.x - radius, y: hand.y - radius, width: 2 * radius, height: 2 * radius))
            canvas.fill(circle, with: .color(Self.skin.opacity(strength)))
            canvas.stroke(circle, with: .color(.black.opacity(0.75 * strength)), lineWidth: max(0.02 * unit, 1))
        }
    }

    private struct Arms {
        let from: CGPoint
        let hand: CGPoint
        let to: CGPoint
    }

    /// From the shoulders to the joined hands in the middle.
    private func arms(of hold: Handhold, _ poses: [Pose], _ center: CGPoint, _ unit: Double) -> Arms {
        func point(_ position: Point) -> CGPoint { CGPoint(x: center.x + position.x * unit, y: center.y - position.y * unit) }
        let first = poses[hold.first], second = poses[hold.second]
        return Arms(from: point(first.shoulder(hold.firstHand, width: Self.dancerSize)),
                    hand: point((first.position + second.position) / 2),
                    to: point(second.shoulder(hold.secondHand, width: Self.dancerSize)))
    }

    private func draw(_ arms: Arms, _ strength: Double, on canvas: GraphicsContext, unit: Double) {
        let path = Path { path in
            path.move(to: arms.from)
            path.addLine(to: arms.hand)
            path.addLine(to: arms.to)
        }
        for (color, width) in [(Color.black.opacity(0.75), 0.1), (Self.skin, 0.065)] {
            canvas.stroke(path, with: .color(color.opacity(strength)),
                          style: StrokeStyle(lineWidth: width * unit, lineCap: .round, lineJoin: .round))
        }
    }

    private func draw(_ dancer: Dancer, facing: Double, on canvas: GraphicsContext, size: Double) {
        let isRecognizable = session.isRecognizable(dancer)
        let color = isRecognizable ? Self.colors[(dancer.couple - 1) % 4] : Self.anonymous
        let outline = GraphicsContext.Shading.color(.black.opacity(0.75))

        var turned = canvas
        turned.rotate(by: .degrees(facing))
        let nose = Path(ellipseIn: CGRect(x: -0.13 * size, y: -0.68 * size, width: 0.26 * size, height: 0.26 * size))
        turned.fill(nose, with: outline)

        let box = CGRect(x: -size / 2, y: -size / 2, width: size, height: size)
        let body = dancer.role == .boy ? Path(roundedRect: box, cornerRadius: 0.1 * size) : Path(ellipseIn: box)
        turned.fill(body, with: .color(color))
        turned.stroke(body, with: outline, lineWidth: max(0.04 * size, 1))

        guard isRecognizable else { return }
        canvas.draw(Text("\(dancer.couple)").font(.system(size: 0.55 * size, weight: .bold, design: .rounded))
            .foregroundStyle(.black), at: .zero)
    }

    /// In units of the dance floor.
    private static let dancerSize = 0.62
    private static let skin = Color(red: 0.96, green: 0.80, blue: 0.66)
    private static let anonymous = Color(white: 0.78)

    /// Light enough for black numbers. The same order as in the command line tool.
    private static let colors = [
        Color(red: 1.00, green: 0.45, blue: 0.42),
        Color(red: 0.42, green: 0.80, blue: 0.45),
        Color(red: 0.98, green: 0.82, blue: 0.30),
        Color(red: 0.45, green: 0.72, blue: 1.00),
    ]
}
