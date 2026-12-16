import KeepAwakeCore
import SwiftUI

struct LogsWindowView: View {
  let model: KeepAwakeViewModel
  @LocalState private var query = ""
  @LocalState private var severity = "All"
  @LocalState private var subsystem = "Subsystem"
  @LocalState private var selected: Date?
  @LocalState private var clear = false
  @LocalState private var feedback = ""
  @FocusState private var searching: Bool
  private var t = Theme()
  struct Row: Identifiable {
    let entry: DiagnosticLogEntry
    var id: Date { entry.timestamp }
    var message: String { entry.message.isEmpty ? entry.event : entry.message }
    var title: String { entry.level.rawValue.capitalized }
    var symbol: String {
      switch entry.level {
      case .error: "exclamationmark.octagon.fill"
      case .warning: "exclamationmark.triangle.fill"
      default: "info.circle"
      }
    }
  }
  var rows: [Row] {
    model.entries.reversed().map { Row(entry: $0) }.filter { row in
      (severity == "All" || row.title == severity)
        && (subsystem == "Subsystem" || subsystem == row.entry.subsystem)
        && (query.isEmpty || row.message.localizedCaseInsensitiveContains(query)
          || row.entry.subsystem.localizedCaseInsensitiveContains(query))
    }
  }
  var data: [String] {
    let cap = model.cap
    let assertions =
      model.effective
      ? "PreventUserIdleSystemSleep × 1"
        + (model.record?.networkActive == true ? " • NetworkClientActive × 1" : "")
      : model.record == nil ? "No owned assertions" : "Checking assertions…"
    return [
      assertions, "SleepDisabled  " + yes(cap.sleepDisabled), "Closed-Lid  " + model.badge,
      "Watchdog  " + model.watchdog, "Power  " + model.source,
      "Thermal  " + model.snapshot.thermal.level.rawValue.capitalized,
    ]
  }
  var diagnostics: String {
    ([model.status, model.cap.sampledAt.ISO8601Format()] + data).joined(separator: "\n")
  }
  @ViewBuilder var actions: some View {
    Button("Copy Diagnostics") { feedback = copyText(diagnostics) ? "Copied" : "Copy failed" }
    Button("Export Logs…") { export() }.disabled(rows.isEmpty)
    Button("Clear Logs…") { clear = true }.disabled(model.entries.isEmpty)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Label("Live Diagnostics", systemImage: "waveform.path.ecg").font(.headline)
          Text(model.cap.sampledAt.formatted(date: .abbreviated, time: .standard)).font(.caption)
            .foregroundStyle(t.detail)
          Spacer()
          if model.pending == "Refresh" {
            Busy()
          } else {
            Button("Refresh", systemImage: "arrow.clockwise") { model.refresh() }.disabled(
              model.pending != nil)
          }
        }
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
          ForEach([0, 2, 4], id: \.self) { i in
            GridRow {
              Text(data[i]).frame(maxWidth: .infinity, alignment: .leading)
              Text(data[i + 1]).frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }.font(.system(size: 12)).foregroundStyle(t.secondary)
      }.padding(12).card(t)
      HStack {
        Picker("Level", selection: $severity) {
          ForEach(["All", "Info", "Warning", "Error"], id: \.self) { Text($0) }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 260)
        TextField("Search logs", text: $query).textFieldStyle(.roundedBorder).focused($searching)
        Picker("Subsystem", selection: $subsystem) {
          Text("Subsystem").tag("Subsystem")
          ForEach(Set(model.entries.map(\.subsystem)).sorted(), id: \.self) { Text($0) }
        }.labelsHidden().frame(width: 130)
      }.background(Button("Find") { searching = true }.keyboardShortcut("f").hidden())
      table
      if let row = rows.first(where: { $0.id == selected }) {
        VStack(alignment: .leading, spacing: 6) {
          Text(row.id.formatted(date: .complete, time: .complete) + " • " + row.entry.event)
            .foregroundStyle(t.detail)
          Text(row.message)
        }.textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading).card(
          t, t.inset)
      }
      HStack {
        Text(model.failure ?? (feedback.isEmpty ? "\(rows.count) entries" : feedback)).font(
          .caption
        ).foregroundStyle(t.detail)
        Spacer()
        if model.frozen != nil { actions }

      }
    }.padding(16).frame(minWidth: 640, minHeight: 420).foregroundStyle(t.ink).background(t.backdrop)
      .toolbar {
        if model.frozen == nil { ToolbarItemGroup(placement: .primaryAction) { actions } }
      }
      .onAppear { model.refresh() }
      .alert("Clear all local diagnostics?", isPresented: $clear) {
        Button("Cancel", role: .cancel) {}
        Button("Clear Logs", role: .destructive) {
          Task {
            await model.logs?.clear()
            selected = nil
            subsystem = "Subsystem"
            feedback = ""
          }
        }
      } message: {
        Text(
          "This includes entries hidden by filters. Session history and recovery records are preserved."
        )
      }
  }
  var table: some View {
    Table(rows, selection: $selected) {
      TableColumn("Time") { row in
        Text(
          row.id.formatted(
            Date.FormatStyle(locale: Locale(identifier: "en_US_POSIX"))
              .hour(.twoDigits(amPM: .omitted)).minute().second().secondFraction(.fractional(3)))
        ).monospacedDigit()
      }.width(104)
      TableColumn("Level") { row in
        HStack(spacing: 4) {
          Image(systemName: row.symbol)
          Text(row.title)
        }.foregroundStyle(
          row.entry.level == .error
            ? t.error : row.entry.level == .warning ? t.limited : t.secondary)
      }.width(84)
      TableColumn("Subsystem") { row in
        Text(row.entry.subsystem).padding(.horizontal, 6).background(t.raised, in: Capsule())
      }.width(108)
      TableColumn("Message") { row in Text(row.message).lineLimit(1) }
    }.environment(\.defaultMinListRowHeight, 30).overlay {
      if rows.isEmpty {
        VStack {
          Text(model.entries.isEmpty ? "No log entries" : "No matching entries")
          if !model.entries.isEmpty {
            Button("Reset Filters") {
              query = ""
              severity = "All"
              subsystem = "Subsystem"
            }
          }
        }
      }
    }
  }
  func export() {
    let items = rows
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "KeepAwake.json"
    panel.message = "Export \(items.count) filtered entries"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let safe = items.map {
        [
          "timestamp": $0.id.ISO8601Format(), "level": $0.title, "subsystem": $0.entry.subsystem,
          "event": $0.entry.event,
        ]
      }
      try JSONSerialization.data(withJSONObject: safe, options: [.prettyPrinted, .sortedKeys])
        .write(to: url, options: .atomic)
      feedback = "Exported \(items.count) entries"
    } catch { feedback = "Export failed. " + error.localizedDescription }
  }
}
