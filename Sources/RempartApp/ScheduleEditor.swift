import AppKit
import RempartCore
import SwiftUI

// MARK: - Schedule tab

/// Week editor: the grid shows, creates, moves and resizes time windows;
/// the inspector edits the selected day with the keyboard.
struct ScheduleTab: View {
    @ObservedObject var model: AppModel
    @State private var selectedDay = Calendar.current.component(.weekday, from: Date())
    @State private var selectedSlot: UUID?

    private var hasSlots: Bool {
        model.draft.week.contains { !$0.slots.filter(\.isValid).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle("Weekly schedule", isOn: $model.draft.scheduleEnabled)
                        .toggleStyle(AppSwitchStyle())
                        .font(.headline)
                    Text("During each time window, your websites are blocked automatically, even when the app is closed.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(ScheduleText.weeklyTotal(model.draft.week, enabled: model.draft.scheduleEnabled))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if !model.draft.scheduleEnabled && hasSlots {
                DisabledScheduleBanner { model.draft.scheduleEnabled = true }
            }

            WeekGrid(week: $model.draft.week,
                     scheduleEnabled: $model.draft.scheduleEnabled,
                     selectedDay: $selectedDay,
                     selectedSlot: $selectedSlot)

            DayInspector(week: $model.draft.week,
                         scheduleEnabled: $model.draft.scheduleEnabled,
                         day: selectedDay,
                         selectedSlot: $selectedSlot)

            Spacer(minLength: 0)
        }
        .padding(8)
    }
}

/// The schedule is off while windows exist: say so clearly.
private struct DisabledScheduleBanner: View {
    let enable: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pause.circle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("The schedule is turned off").font(.callout.weight(.semibold))
                Text("The time windows below block nothing until you turn it on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Turn On Schedule", action: enable)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Text

enum ScheduleText {
    /// "07:00", and "24:00" for midnight at the end of a window.
    static func time(_ minutes: Int, isEnd: Bool = false) -> String {
        let m = (isEnd && minutes % 1440 == 0) ? 1440 : minutes
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    static func range(_ slot: TimeSlot) -> String {
        "\(time(slot.start))–\(time(slot.end, isEnd: true))"
    }

    /// Window label depending on the room available: "09:00–12:00", else "9–12"
    /// (whole hours) or "09:00", else nothing (the tooltip remains).
    static func label(_ slot: TimeSlot, width: CGFloat) -> String? {
        if width > 84 { return range(slot) }
        guard width > 36 else { return nil }
        let end = slot.end == 0 ? 1440 : slot.end
        if slot.start % 60 == 0 && end % 60 == 0 { return "\(slot.start / 60)–\(end / 60)" }
        return width > 48 ? time(slot.start) : nil
    }

    static func length(_ slot: TimeSlot) -> Int {
        slot.crossesMidnight ? 1440 - slot.start + slot.end : slot.end - slot.start
    }

    static func weeklyTotal(_ week: [DayPlan], enabled: Bool) -> String {
        let minutes = week.filter(\.enabled).flatMap(\.slots).filter(\.isValid).map(length).reduce(0, +)
        if minutes == 0 { return L("No time windows") }
        let total = Formatters.duration(minutes: minutes)
        return enabled ? L("\(total) per week") : L("\(total) per week · off")
    }

    /// An end at 24:00 is stored as 00:00 (window until midnight), except for
    /// a whole day, which would become 00:00 → 00:00 (invalid).
    static func storedEnd(start: Int, end: Int) -> Int {
        guard end >= 1440 else { return end }
        return start == 0 ? 1439 : 0
    }
}

// MARK: - Grid

/// A piece of a window drawn on one row. An overnight window gives two
/// pieces: the end of the day and the start of the next one.
private struct Segment: Identifiable {
    let ownerDay: Int
    let slot: TimeSlot
    let start: Int
    let end: Int
    var id: String { "\(slot.id)-\(start)" }
    /// "Next day" pieces can be selected but not edited with the mouse.
    var isContinuation: Bool { start == 0 && slot.start != 0 }
}

struct WeekGrid: View {
    @Binding var week: [DayPlan]
    @Binding var scheduleEnabled: Bool
    @Binding var selectedDay: Int
    @Binding var selectedSlot: UUID?

    static let labelWidth: CGFloat = 96
    static let rowHeight: CGFloat = 30

    private var isEmpty: Bool { !week.contains { !$0.slots.isEmpty } }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let calendar = Calendar.current
            let today = calendar.component(.weekday, from: context.date)
            let c = calendar.dateComponents([.hour, .minute], from: context.date)
            let nowMinute = (c.hour ?? 0) * 60 + (c.minute ?? 0)

            VStack(spacing: 4) {
                hourHeader
                VStack(spacing: 4) {
                ForEach(DayPlan.displayOrder, id: \.self) { weekday in
                    DayTrackRow(
                        weekday: weekday,
                        plan: week.first { $0.id == weekday },
                        segments: segments(for: weekday),
                        isSelected: weekday == selectedDay,
                        isToday: weekday == today,
                        nowMinute: nowMinute,
                        selectedSlot: selectedSlot,
                        scheduleEnabled: scheduleEnabled,
                        onSelect: { day, slot in
                            selectedDay = day
                            selectedSlot = slot
                        },
                        onCreate: { start, end in create(weekday, start, end) },
                        onChange: { id, start, end in update(weekday, id, start, end) }
                    )
                }
                }
                .overlay {
                    if isEmpty { emptyState }
                }
                Text("Drag across an empty row to create a time window · drag a window to move it, drag its edges to resize it")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, Self.labelWidth)
                    .padding(.top, 4)
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06)))
        }
    }

    private var emptyState: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.draw")
            Text("Drag across a day’s row to create your first time window")
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .padding(.leading, Self.labelWidth)
        .allowsHitTesting(false)
    }

    private var hourHeader: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.labelWidth, height: 1)
            GeometryReader { geo in
                ForEach([0, 3, 6, 9, 12, 15, 18, 21, 24], id: \.self) { hour in
                    Text("\(hour)")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .position(x: geo.size.width * CGFloat(hour) / 24, y: 6)
                }
            }
            .frame(height: 12)
            .padding(.trailing, 6)
        }
    }

    private func segments(for weekday: Int) -> [Segment] {
        var result: [Segment] = []
        if let plan = week.first(where: { $0.id == weekday }) {
            for slot in plan.slots where slot.isValid {
                result.append(Segment(ownerDay: weekday, slot: slot, start: slot.start,
                                      end: slot.crossesMidnight ? 1440 : slot.end))
            }
        }
        let previous = weekday == 1 ? 7 : weekday - 1
        if let plan = week.first(where: { $0.id == previous }) {
            for slot in plan.slots where slot.isValid && slot.crossesMidnight && slot.end > 0 {
                result.append(Segment(ownerDay: previous, slot: slot, start: 0, end: slot.end))
            }
        }
        return result
    }

    private func create(_ weekday: Int, _ start: Int, _ end: Int) {
        guard let index = week.firstIndex(where: { $0.id == weekday }),
              week[index].slots.count < DayPlan.maxSlots else { return }
        // First window of the week: turn the schedule on, otherwise it would block nothing.
        if isEmpty { scheduleEnabled = true }
        let slot = TimeSlot(start: start, end: ScheduleText.storedEnd(start: start, end: end))
        week[index].enabled = true
        week[index].slots.append(slot)
        week[index].slots.sort { $0.start < $1.start }
        selectedDay = weekday
        selectedSlot = slot.id
    }

    private func update(_ weekday: Int, _ id: UUID, _ start: Int, _ end: Int) {
        guard let i = week.firstIndex(where: { $0.id == weekday }),
              let j = week[i].slots.firstIndex(where: { $0.id == id }) else { return }
        week[i].slots[j].start = start % 1440
        week[i].slots[j].end = ScheduleText.storedEnd(start: start % 1440, end: end)
        selectedDay = weekday
        selectedSlot = id
    }
}

private struct DayTrackRow: View {
    let weekday: Int
    let plan: DayPlan?
    let segments: [Segment]
    let isSelected: Bool
    let isToday: Bool
    let nowMinute: Int
    let selectedSlot: UUID?
    let scheduleEnabled: Bool
    let onSelect: (Int, UUID?) -> Void
    let onCreate: (Int, Int) -> Void
    let onChange: (UUID, Int, Int) -> Void

    private enum DragMode {
        case create
        case move(TimeSlot)
        case resizeStart(TimeSlot)
        case resizeEnd(TimeSlot)
        case none
    }

    @State private var mode: DragMode?
    @State private var draft: (start: Int, end: Int)?

    private static let edgeTolerance: CGFloat = 7

    private var dayEnabled: Bool { plan?.enabled ?? false }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(Formatters.dayName(weekday))
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(dayEnabled ? Color.primary : Color.secondary)
                if isToday {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                        .help("Today")
                }
            }
            .frame(width: WeekGrid.labelWidth - 8, alignment: .leading)
            .padding(.leading, 8)

            GeometryReader { geo in
                track(width: geo.size.width)
            }
            .frame(height: WeekGrid.rowHeight - 8)
            .padding(.trailing, 6)
        }
        .frame(height: WeekGrid.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { onSelect(weekday, nil) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect(weekday, nil) }
    }

    // MARK: Track

    private func track(width: CGFloat) -> some View {
        let x = { (minute: Int) in width * CGFloat(minute) / 1440 }
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.primary.opacity(0.05))
            ForEach([360, 720, 1080], id: \.self) { m in
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 1)
                    .offset(x: x(m))
            }
            ForEach(segments) { segment in
                block(segment, x: x(segment.start), width: max(4, x(segment.end) - x(segment.start)))
            }
            if let draft, case .create = mode {
                let lo = min(draft.start, draft.end), hi = max(draft.start, draft.end)
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.accentColor.opacity(0.25))
                    .overlay(RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                    .overlay(
                        Text("\(ScheduleText.time(lo))–\(ScheduleText.time(hi, isEnd: true))")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                            .fixedSize()
                    )
                    .frame(width: max(4, x(hi) - x(lo)))
                    .offset(x: x(lo))
            }
            if isToday {
                Capsule()
                    .fill(Color.primary.opacity(0.75))
                    .frame(width: 2)
                    .padding(.vertical, -3)
                    .offset(x: x(nowMinute) - 1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): cursor(for: hit(point.x, width)).set()
            case .ended: NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in dragChanged(value, width: width) }
                .onEnded { value in dragEnded(value, width: width) }
        )
    }

    private func block(_ segment: Segment, x: CGFloat, width: CGFloat) -> some View {
        let selected = segment.slot.id == selectedSlot
        let active = scheduleEnabled && (segment.ownerDay == weekday ? dayEnabled : true)
        return RoundedRectangle(cornerRadius: 5)
            .fill(active ? Color.accentColor : Color(nsColor: .systemGray).opacity(0.55))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.primary.opacity(selected ? 0.6 : 0), lineWidth: 2)
            )
            .overlay(alignment: .leading) {
                if let label = ScheduleText.label(segment.slot, width: width) {
                    Text(label)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
            }
            .frame(width: width)
            .offset(x: x)
            .help(ScheduleText.range(segment.slot))
    }

    // MARK: Interaction

    private enum Hit {
        case empty
        case body(Segment)
        case startEdge(Segment)
        case endEdge(Segment)
    }

    private func hit(_ x: CGFloat, _ width: CGFloat) -> Hit {
        let px = { (minute: Int) in width * CGFloat(minute) / 1440 }
        for segment in segments {
            let lo = px(segment.start), hi = px(segment.end)
            guard x >= lo - Self.edgeTolerance && x <= hi + Self.edgeTolerance else { continue }
            if segment.isContinuation || segment.ownerDay != weekday { return .body(segment) }
            let canResizeEnd = !segment.slot.crossesMidnight
            if abs(x - lo) <= Self.edgeTolerance && hi - lo > Self.edgeTolerance * 2 { return .startEdge(segment) }
            if canResizeEnd && abs(x - hi) <= Self.edgeTolerance && hi - lo > Self.edgeTolerance * 2 { return .endEdge(segment) }
            if x >= lo && x <= hi { return .body(segment) }
        }
        return .empty
    }

    private func cursor(for hit: Hit) -> NSCursor {
        switch hit {
        case .empty: return .crosshair
        case .startEdge, .endEdge: return .resizeLeftRight
        case .body(let segment):
            return segment.isContinuation || segment.ownerDay != weekday ? .pointingHand : .openHand
        }
    }

    private func dragChanged(_ value: DragGesture.Value, width: CGFloat) {
        if mode == nil {
            switch hit(value.startLocation.x, width) {
            case .empty: mode = .create
            case .startEdge(let s): mode = .resizeStart(s.slot)
            case .endEdge(let s): mode = .resizeEnd(s.slot)
            case .body(let s): mode = (s.isContinuation || s.ownerDay != weekday) ? DragMode.none : .move(s.slot)
            }
        }
        guard abs(value.translation.width) > 4, let mode else { return }
        let minute = snap(value.location.x, width)
        let delta = snapDelta(value.translation.width, width)

        switch mode {
        case .create:
            draft = (snap(value.startLocation.x, width), minute)
        case .move(let slot):
            NSCursor.closedHand.set()
            let length = ScheduleText.length(slot)
            if slot.crossesMidnight {
                let start = ((slot.start + delta) % 1440 + 1440) % 1440
                onChange(slot.id, start, (start + length) % 1440)
            } else {
                let start = max(0, min(1440 - length, slot.start + delta))
                onChange(slot.id, start, start + length)
            }
        case .resizeStart(let slot):
            let end = slot.crossesMidnight ? 1440 : slot.end
            let start = max(0, min(end - 15, minute))
            onChange(slot.id, start, slot.crossesMidnight ? slot.end : end)
        case .resizeEnd(let slot):
            onChange(slot.id, slot.start, max(slot.start + 15, min(1440, minute)))
        case .none:
            break
        }
    }

    private func dragEnded(_ value: DragGesture.Value, width: CGFloat) {
        defer {
            mode = nil
            draft = nil
            cursor(for: hit(value.location.x, width)).set()
        }
        let moved = abs(value.translation.width) > 4
        if case .create = mode, let draft, abs(draft.end - draft.start) >= 15 {
            onCreate(min(draft.start, draft.end), max(draft.start, draft.end))
            return
        }
        if moved, let mode {
            switch mode {
            case .move, .resizeStart, .resizeEnd: return
            default: break
            }
        }
        // Plain click: select the window under the pointer, otherwise the day.
        switch hit(value.location.x, width) {
        case .body(let s), .startEdge(let s), .endEdge(let s): onSelect(s.ownerDay, s.slot.id)
        case .empty: onSelect(weekday, nil)
        }
    }

    private func snap(_ x: CGFloat, _ width: CGFloat) -> Int {
        let minute = Double(max(0, min(width, x)) / width) * 1440
        return min(1440, max(0, Int((minute / 15).rounded()) * 15))
    }

    private func snapDelta(_ dx: CGFloat, _ width: CGFloat) -> Int {
        Int((Double(dx / width) * 1440 / 15).rounded()) * 15
    }

    private var accessibilityText: String {
        let name = Formatters.dayName(weekday)
        guard let plan, plan.enabled, !plan.slots.isEmpty else { return L("\(name), no time windows") }
        return "\(name), " + plan.slots.filter(\.isValid).map(ScheduleText.range).joined(separator: ", ")
    }
}

// MARK: - Day inspector

struct DayInspector: View {
    @Binding var week: [DayPlan]
    @Binding var scheduleEnabled: Bool
    let day: Int
    @Binding var selectedSlot: UUID?

    private var index: Int? { week.firstIndex { $0.id == day } }

    var body: some View {
        if let index {
            let plan = week[index]
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text(Formatters.dayName(day))
                        .font(.title3.weight(.semibold))
                    Toggle(plan.enabled ? L("On") : L("Off"), isOn: $week[index].enabled)
                        .toggleStyle(AppSwitchStyle())
                        .controlSize(.small)
                        .help(plan.enabled ? L("Turn this day off") : L("Turn this day on"))
                    Spacer()
                    copyMenu(from: plan)
                }

                if plan.slots.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "hand.draw").foregroundStyle(.secondary)
                        Text("No time windows on this day. Drag across its row in the grid, or add one.")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .padding(.vertical, 6)
                } else {
                    VStack(spacing: 2) {
                        ForEach($week[index].slots) { $slot in
                            SlotRow(slot: $slot,
                                    selected: slot.id == selectedSlot,
                                    onSelect: { selectedSlot = slot.id },
                                    onDelete: { delete(slot.id, at: index) })
                        }
                    }
                }

                HStack {
                    Button {
                        add(at: index)
                    } label: {
                        Label("Add Time Window", systemImage: "plus")
                    }
                    .disabled(plan.slots.count >= DayPlan.maxSlots)
                    .help(plan.slots.count >= DayPlan.maxSlots ? L("Up to 8 time windows per day") : L("Add a time window to this day"))
                    if hasOverlap(plan) {
                        Label("Some time windows overlap: they will be merged.", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06)))
            .opacity(plan.enabled ? 1 : 0.75)
        }
    }

    private func copyMenu(from plan: DayPlan) -> some View {
        Menu {
            Button("Weekdays (Mon–Fri)") { copy(plan, to: [2, 3, 4, 5, 6]) }
            Button("Weekend (Sat–Sun)") { copy(plan, to: [7, 1]) }
            Button("Every Day") { copy(plan, to: DayPlan.displayOrder) }
            Divider()
            ForEach(DayPlan.displayOrder.filter { $0 != day }, id: \.self) { target in
                Button(Formatters.dayName(target)) { copy(plan, to: [target]) }
            }
        } label: {
            Label("Copy To", systemImage: "doc.on.doc")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Copy this day’s time windows to other days")
    }

    private func copy(_ source: DayPlan, to days: [Int]) {
        for target in days where target != source.id {
            guard let i = week.firstIndex(where: { $0.id == target }) else { continue }
            week[i].enabled = source.enabled
            week[i].slots = source.slots.map { TimeSlot(start: $0.start, end: $0.end) }
        }
    }

    private func add(at index: Int) {
        if !week.contains(where: { !$0.slots.isEmpty }) { scheduleEnabled = true }
        let start = min(week[index].slots.map { $0.crossesMidnight ? 1440 : $0.end }.max() ?? 9 * 60, 22 * 60)
        let slot = TimeSlot(start: start, end: min(start + 60, 1439))
        week[index].enabled = true
        week[index].slots.append(slot)
        selectedSlot = slot.id
    }

    private func delete(_ id: UUID, at index: Int) {
        // Deferred: removing while a ForEach over bindings iterates crashes SwiftUI.
        DispatchQueue.main.async {
            week[index].slots.removeAll { $0.id == id }
            if selectedSlot == id { selectedSlot = nil }
        }
    }

    private func hasOverlap(_ plan: DayPlan) -> Bool {
        let ranges = plan.slots.filter(\.isValid)
            .map { ($0.start, $0.crossesMidnight ? 1440 : $0.end) }
            .sorted { $0.0 < $1.0 }
        return zip(ranges, ranges.dropFirst()).contains { $0.1 > $1.0 }
    }
}

private struct SlotRow: View {
    @Binding var slot: TimeSlot
    let selected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.accentColor)
                .frame(width: 4, height: 18)
                .opacity(selected ? 1 : 0.5)
            Text("From").foregroundStyle(.secondary)
            TimeField(minutes: $slot.start)
            Text("to").foregroundStyle(.secondary)
            TimeField(minutes: $slot.end)
            Group {
                if !slot.isValid {
                    Label("Start and end are the same", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                } else if slot.crossesMidnight {
                    Text(slot.end == 0 ? L("until midnight") : L("next day · \(Formatters.duration(minutes: ScheduleText.length(slot)))"))
                        .foregroundStyle(.secondary)
                } else {
                    Text(Formatters.duration(minutes: ScheduleText.length(slot)))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .monospacedDigit()
            Spacer()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete this time window")
            .accessibilityLabel("Delete time window \(ScheduleText.range(slot))")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor.opacity(0.08) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }
}

struct TimeField: View {
    @Binding var minutes: Int

    private var date: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { newValue in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }
        )
    }

    var body: some View {
        DatePicker("", selection: date, displayedComponents: .hourAndMinute)
            .labelsHidden()
            .datePickerStyle(.field)
            .fixedSize()
    }
}
