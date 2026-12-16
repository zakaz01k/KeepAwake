import KeepAwakeCore
import SwiftUI

struct SheetsView: View {
  @Bindable var model: KeepAwakeViewModel
  let dialog: Dialog
  @Environment(\.openWindow) var open
  @FocusState private var cancel: Bool
  @LocalState private var selection: ProcessIdentity?
  @LocalState private var search = ""
  @LocalState private var current = false
  private var t = Theme()
  var body: some View {
    Group {
      if dialog == .processes || dialog == .tasks {
        picker
      } else {
        VStack(alignment: .leading, spacing: 16) {
          ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
          }
          if let error = model.failure { Text(error).foregroundStyle(t.error) }
          HStack(spacing: 8) {
            if model.failure != nil || !model.helper { Button("View Logs") { open.raise("logs") } }
            Spacer()
            Button("Cancel") { model.dialog = nil }.keyboardShortcut(.cancelAction).focused($cancel)
            if model.pending != nil {
              ProgressView().controlSize(.small)
              Text(dialog == .restore ? "Restoring…" : "Authorizing…")
            } else if dialog == .consent {
              Button("Authorize & Enable") { model.start(.closedLid, consent: true) }.buttonStyle(
                .borderedProminent
              ).tint(t.active).disabled(!model.helper || model.blocked || !model.ask || model.record != nil)
            } else {
              Button(model.failure == nil ? "Restore" : "Retry") { model.restore(keep: false) }
                .disabled(model.record != nil)
            }
          }.disabled(model.pending != nil)
        }.padding(24).frame(width: 480).frame(
          maxHeight: model.frozen == nil ? (NSScreen.main?.visibleFrame.height ?? 800) - 64 : 700
        ).fixedSize(horizontal: false, vertical: true)
      }
    }.foregroundStyle(t.ink).background(t.backdrop).interactiveDismissDisabled(model.pending != nil)
      .onAppear { cancel = true }
  }
  var content: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Image(systemName: "lock").frame(width: 32, height: 32).background(
          t.raised, in: RoundedRectangle(cornerRadius: 8))
        Text(dialog == .consent ? "Enable Closed-Lid Override?" : "Safe Restore Sleep Settings")
          .font(.system(size: 16, weight: .semibold))
      }
      if dialog == .consent {
        Text(
          "Without a compatible external display setup, idle sleep prevention alone may not keep this Mac awake when you close the lid. This override changes a system-wide power setting and requires an administrator."
        )
        Text("pmset -a disablesleep 1").well(t)
        VStack(alignment: .leading, spacing: 6) {
          Label("Keep your Mac ventilated.", systemImage: "exclamationmark.triangle.fill").font(
            .headline
          ).foregroundStyle(t.limited)
          Text(
            "An awake Mac can heat up and drain its battery. Never put it in a bag or backpack while this override is active."
          )
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
          .background(t.limited.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
          .card(t, t.card.opacity(0.001), radius: 10)
          .background(t.card, in: RoundedRectangle(cornerRadius: 10))
        Text("When the session ends, KeepAwake requests restoration and checks the result.")
      } else {
        Text("SleepDisabled = " + (model.cap.sleepDisabled.map { $0 ? "1" : "0" } ?? "Unknown"))
          .font(.headline)
        Text(
          "Restoring changes system-wide sleep policy. Another tool may own this setting. Restore only if you intend to allow sleep. KeepAwake will check ownership and verify the result."
        )
        if model.cap.sleepDisabled == true {
          Button("Keep Existing Setting") { model.restore(keep: true) }.disabled(
            model.pending != nil || model.record != nil)
          Text("Keep the existing setting and use assertions only.").foregroundStyle(t.detail)
        }
      }
      Text("pmset -a disablesleep 0").well(t)
      if dialog == .consent {
        Text(
          model.helper
            ? "The watchdog attempts to restore sleep if KeepAwake stops unexpectedly. If restoration cannot be verified, use Safe Restore Sleep Settings."
            : "Automatic recovery unavailable. Override cannot be enabled."
        ).foregroundStyle(model.helper ? t.secondary : t.error)
      }
    }.fixedSize(horizontal: false, vertical: true)
  }
  var filtered: [RunningProcessInfo] {
    model.processes.filter {
      search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
        || String($0.identity.pid).contains(search)
    }
  }
  func tracked(_ item: RunningProcessInfo) -> Bool {
    model.snapshot.tasks.contains { $0.root == item.identity }
  }
  var picker: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Track Process").font(.system(size: 16, weight: .semibold))
      Picker("List", selection: $current) {
        Text("Running Processes").tag(false)
        Text("Current Tasks").tag(true)
      }.labelsHidden().pickerStyle(.segmented)
      if current {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
          List(model.snapshot.tasks, id: \.id) { task in
            TaskRow(model: model, task: task, now: tick.date)
          }.overlay { if model.snapshot.tasks.isEmpty { Text("No tracked processes") } }
        }
      } else {
        TextField("Search by name or PID", text: $search)
        Table(filtered.map { ProcessRow(info: $0) }, selection: $selection) {
          TableColumn("Name") { row in Text(row.info.name).lineLimit(1).truncationMode(.middle) }
          TableColumn("PID") { row in Text(String(row.id.pid)).monospacedDigit() }.width(70)
          TableColumn("Status") { row in
            if tracked(row.info) {
              Text("Tracked").foregroundStyle(t.detail)
            } else if row.info.isSuggested {
              Label("Suggested", systemImage: "star.fill").foregroundStyle(t.secondary)
            }
          }.width(110)
        }.environment(\.defaultMinListRowHeight, 32).overlay {
          if filtered.isEmpty { Text("No matching processes") }
        }
      }
      if let error = model.failure {
        Text(error).foregroundStyle(t.error)
      } else if let selection, !model.processes.contains(where: { $0.identity == selection }) {
        Text("Process ended. Select another process.").foregroundStyle(t.error)
      } else if model.record != nil && model.record?.mode != .smart {
        Text("End the current session first")
      }
      HStack {
        Spacer()
        Button("Cancel") { model.dialog = nil }.keyboardShortcut(.cancelAction)
        if !current {
          let item = filtered.first { $0.identity == selection && !tracked($0) }
          if model.pending == "Track" {
            Busy()
          } else {
            Button("Track") { if let item { model.track(item) } }.keyboardShortcut(.defaultAction)
              .disabled(
                item == nil || model.blocked
                  || (model.record != nil && model.record?.mode != .smart))
          }
        }
      }.disabled(model.pending != nil)
    }.padding(20).frame(width: 520, height: 440).task {
      current = dialog == .tasks
      guard model.manager != nil else { return }
      while !Task.isCancelled {
        let list = await DarwinProcessMonitor().processes()
        guard !Task.isCancelled else { return }
        model.processes = list
        try? await Task.sleep(for: .seconds(3))
      }
    }
  }
  struct ProcessRow: Identifiable {
    let info: RunningProcessInfo
    var id: ProcessIdentity { info.identity }
  }
}
