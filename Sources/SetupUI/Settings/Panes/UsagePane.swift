import Charts
import SwiftUI
import WingsuitCore

struct UsagePane: View {
  @Bindable var usage: UsageModel
  var isPaid: Bool
  @FocusState private var isEditingBudget: Bool
  @FocusState private var isEditingDaily: Bool

  var body: some View {
    Form {
      Section {
        VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
              spent
              Spacer()
              share
            }
            VStack(alignment: .leading) { spent }
          }
          ProgressView(value: min(1, max(0, usage.fraction)))
            .tint(usage.fraction >= 1 ? .red : .accentColor)
            .accessibilityHidden(true)
        }
        .padding(.vertical, DesignTokens.Space.xs)
        .accessibilityElement(children: .combine)
        LabeledContent("Today") { amount(usage.snapshot.todayUSD) }
        LabeledContent("Since \(AppIdentity.name) was opened") { amount(usage.snapshot.sessionUSD) }
      } footer: {
        if !isPaid {
          Explanation("Models on this Mac are free.")
        }
      }
      Section {
        LabeledContent("Weekly budget") {
          HStack(spacing: DesignTokens.Space.xs) {
            TextField("Weekly budget", text: $usage.budgetText)
              .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
              .textFieldStyle(.roundedBorder).frame(width: 96)
              .focused($isEditingBudget)
              .onSubmit { usage.commitBudget() }
              .onChange(of: isEditingBudget) { _, isEditing in
                if !isEditing { usage.commitBudget() }
              }
              .accessibilityLabel("Weekly budget in dollars")
            Stepper(
              "Weekly budget", onIncrement: { usage.stepBudget(by: 1) },
              onDecrement: { usage.stepBudget(by: -1) }
            )
            .labelsHidden()
          }
          .environment(\.layoutDirection, .leftToRight)
        }
        Toggle(isOn: $usage.hasDailyLimit) {
          Text("Daily limit")
          Text("Stops for the day when it’s reached")
        }
        if usage.hasDailyLimit {
          LabeledContent("At most per day") {
            TextField("At most per day", text: $usage.dailyText)
              .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
              .textFieldStyle(.roundedBorder).frame(width: 96)
              .environment(\.layoutDirection, .leftToRight)
              .focused($isEditingDaily)
              .onSubmit { usage.commitDaily() }
              .onChange(of: isEditingDaily) { _, isEditing in
                if !isEditing { usage.commitDaily() }
              }
              .accessibilityLabel("Daily limit in dollars")
          }
        }
        if let problem = usage.problem { ProblemView(problem: SetupProblem(message: problem)) }
      } footer: {
        Explanation(
          "\(AppIdentity.name) tells you as the week’s budget fills up, asks before it goes past half, and stops when it’s used up. Listening costs nothing."
        )
      }
      if usage.hasHistory {
        Section("Last weeks") { SpendingChart(weeks: usage.weeks, budget: usage.budget) }
      }
    }
    .task {
      while !Task.isCancelled {
        await usage.refresh()
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }

  @ViewBuilder private var spent: some View {
    Text(BudgetInput.spent(usage.snapshot.weekUSD)).setupFont(.hero).monospacedDigit()
      .lineLimit(1).fixedSize()
    Text("of \(BudgetInput.money(usage.budget)) this week").foregroundStyle(.secondary)
      .lineLimit(1).fixedSize()
  }

  private var share: some View {
    Text(usage.fraction.formatted(.percent.precision(.fractionLength(0))))
      .monospacedDigit().foregroundStyle(.secondary)
  }

  private func amount(_ value: Double) -> some View {
    Text(BudgetInput.spent(value)).monospacedDigit()
  }
}

/// What each of the last weeks cost, with the budget as a line.
struct SpendingChart: View {
  var weeks: [WeeklySpend]
  var budget: Double
  @State private var hovered: Date?
  @Environment(\.dynamicTypeSize) private var typeSize

  /// Large text has room for every other week. The current one is always among them.
  private var labelledWeeks: [String] {
    weeks.enumerated()
      .filter { !typeSize.isAccessibilitySize || (weeks.count - 1 - $0.offset).isMultiple(of: 2) }
      .map { Self.label($0.element.start) }
  }

  var body: some View {
    if weeks.allSatisfy({ $0.usd == 0 }) {
      Text("Nothing spent yet. Each week shows up here.")
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 72)
    } else {
      Chart {
        ForEach(weeks) { week in
          BarMark(
            x: .value("Week", Self.label(week.start)), y: .value("Spent", week.usd),
            width: .fixed(22)
          )
          .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
          .foregroundStyle(Color.accentColor.opacity(isStrong(week) ? 1 : 0.45))
          .annotation(
            position: .top, spacing: 4,
            overflowResolution: .init(x: .fit(to: .plot), y: .disabled)
          ) {
            if isLabelled(week) {
              Text(BudgetInput.spent(week.usd)).setupFont(.caption).monospacedDigit()
            }
          }
          .accessibilityLabel("Week of \(week.start.formatted(.dateTime.day().month(.wide)))")
          .accessibilityValue(BudgetInput.spent(week.usd))
        }
        RuleMark(y: .value("Budget", budget))
          .foregroundStyle(Color.secondary)
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
          .annotation(position: .top, alignment: .leading, spacing: 2) {
            Text("Budget").setupFont(.caption).foregroundStyle(.secondary)
          }
      }
      .chartYAxis {
        AxisMarks(values: .automatic(desiredCount: 3)) { value in
          AxisGridLine().foregroundStyle(Color(nsColor: .separatorColor))
          AxisValueLabel {
            if let amount = value.as(Double.self) {
              Text(BudgetInput.money(amount)).setupFont(.caption)
            }
          }
        }
      }
      .chartXAxis {
        AxisMarks(values: labelledWeeks) { value in
          AxisValueLabel {
            if let week = value.as(String.self) { Text(week).setupFont(.caption) }
          }
        }
      }
      .chartYScale(domain: 0...(max(budget, weeks.map(\.usd).max() ?? 0) * 1.2))
      .chartXSelection(value: selection)
      .frame(height: 170)
      .padding(.top, DesignTokens.Space.s)
    }
  }

  private var selection: Binding<String?> {
    Binding(
      get: { hovered.map(Self.label) },
      set: { label in hovered = weeks.first { Self.label($0.start) == label }?.start })
  }

  private func isStrong(_ week: WeeklySpend) -> Bool {
    hovered == nil ? week.id == weeks.last?.id : week.start == hovered
  }

  private func isLabelled(_ week: WeeklySpend) -> Bool { week.usd > 0 && isStrong(week) }

  private static func label(_ date: Date) -> String {
    date.formatted(.dateTime.day().month(.abbreviated))
  }
}
