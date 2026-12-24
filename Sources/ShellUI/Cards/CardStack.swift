import SwiftUI
import WingsuitCore

/// Only one decision at a time. Temporary notices never cover a question or review.
struct CardStack: View {
  let state: ShellState
  let actions: ShellActions

  var body: some View {
    if let session = state.reviews.first {
      ReviewCard(state: state, session: session).id(session.id)
    } else if let notice = state.budgetNotice, notice.kind != .banner {
      budget(notice)
    } else if let notice = state.budgetNotice {
      budget(notice)
    }
  }

  private func budget(_ notice: BudgetNotice) -> some View {
    surface {
      let isDaily = notice.kind == .exhausted && notice.percent < 100
      if isDaily {
        Text("Today’s limit is used up").font(.headline)
        Text("\(Self.dollars(state.usage.todayUSD)) today.").foregroundStyle(.quiet)
      } else {
        Text("\(notice.percent)% of your weekly budget used").font(.headline)
        BudgetBar(percent: notice.percent)
      }
      if !isDaily, state.usage.weekUSD > 0 {
        Text(
          "\(Self.dollars(state.usage.weekUSD)) of the \(Self.dollars(state.usage.weeklyBudgetUSD)) you allow \(AppIdentity.name) per week."
        )
        .foregroundStyle(.quiet)
      }
      switch notice.kind {
      case .banner: EmptyView()
      case .pauseAndAsk:
        Text("Paid tasks are paused. Would you like to continue?").foregroundStyle(.quiet)
        HStack {
          Button("Change limit…", action: actions.openSettings)
          Spacer()
          Button("Stop for now") { actions.resolveBudget(false) }
          Button("Keep going") { actions.resolveBudget(true) }.buttonStyle(.borderedProminent)
        }
      case .exhausted:
        Text("Paid tasks have stopped. You can change your limits in Settings.")
          .foregroundStyle(.quiet)
        HStack {
          Spacer()
          Button("Open Settings", action: actions.openSettings)
        }
      }
    }
  }

  private static func dollars(_ amount: Double) -> String {
    amount.formatted(.currency(code: "USD").precision(.fractionLength(2)))
  }

  private func surface<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View
  {
    CardSurface(content: content)
  }
}

struct CardSurface<Content: View>: View {
  @ViewBuilder var content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: 10) { content() }
      .fixedSize(horizontal: false, vertical: true)
      .padding(16).frame(width: DesignTokens.Size.answerCardWidth, alignment: .leading)
      .barSurface(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
  }
}

/// The system's own bar turns grey in a panel that doesn't have the keyboard, which is always the case
/// here. This one keeps its colour, and the colour says how close the limit is.
struct BudgetBar: View {
  var percent: Int

  static func color(at percent: Int) -> RGBAColor {
    switch percent {
    case ..<50: DesignTokens.Palette.skySignal
    case ..<90: DesignTokens.Palette.reviewAmber
    default: DesignTokens.Palette.markerRed
    }
  }

  var body: some View {
    Capsule().fill(.primary.opacity(0.1)).frame(height: 7)
      .overlay(alignment: .leading) {
        GeometryReader { area in
          Capsule().fill(Self.color(at: percent).color)
            .frame(width: max(7, area.size.width * min(1, max(0, Double(percent) / 100))))
        }
      }
      .accessibilityElement()
      .accessibilityLabel("Weekly budget used")
      .accessibilityValue("\(percent) percent")
  }
}
