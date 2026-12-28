import Cocoa
import EventKit
import FlutterMacOS

final class MacCalendarChannel: NSObject, FlutterStreamHandler {
  private static let dateWords: Set<String> = {
    let formatter = DateFormatter()
    var words: Set<String> = ["today", "tomorrow", "yesterday", "tonight", "next", "last", "this", "oggi", "domani", "dopodomani", "ieri", "stasera", "prossimo", "prossima", "scorso", "scorsa"]
    for locale in [Locale.autoupdatingCurrent, Locale(identifier: "en"), Locale(identifier: "it")] {
      formatter.locale = locale
      let symbols = formatter.monthSymbols + formatter.shortMonthSymbols + formatter.weekdaySymbols + formatter.shortWeekdaySymbols
      words.formUnion(symbols.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) })
    }
    return words
  }()

  private let store = EKEventStore()
  private let queryQueue = DispatchQueue(label: "io.appflowy.mac-calendar")
  private let dateDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
  private var sink: FlutterEventSink?
  private var changeObserver: NSObjectProtocol?
  private var isRequestingAccess = false

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    let methods = FlutterMethodChannel(name: "appflowy/mac_calendar", binaryMessenger: messenger)
    methods.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "calendar_unavailable", message: nil, details: nil))
        return
      }
      switch call.method {
      case "load":
        self.load(arguments: call.arguments, result: result)
      case "parseEventText":
        self.parseEventText(arguments: call.arguments, result: result)
      case "create", "reschedule", "update", "delete":
        self.write(method: call.method, arguments: call.arguments, result: result)
      case "requestAccess":
        self.requestAccess(result: result)
      case "openSettings":
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"), NSWorkspace.shared.open(url) else {
          result(FlutterError(code: "calendar_settings_unavailable", message: nil, details: nil))
          return
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let updates = FlutterEventChannel(name: "appflowy/mac_calendar/updates", binaryMessenger: messenger)
    updates.setStreamHandler(self)
  }

  deinit {
    stopObserving()
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    stopObserving()
    sink = events
    changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
      self?.sink?(true)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stopObserving()
    return nil
  }

  private func stopObserving() {
    if let observer = changeObserver {
      NotificationCenter.default.removeObserver(observer)
      changeObserver = nil
    }
    sink = nil
  }

  private var access: String {
    let status = EKEventStore.authorizationStatus(for: .event)
    if #available(macOS 14.0, *) {
      if status == .fullAccess { return "ready" }
      if status == .writeOnly { return "needsPermission" }
    } else if status == .authorized {
      return "ready"
    }
    switch status {
    case .notDetermined: return "needsPermission"
    case .restricted: return "restricted"
    default: return "denied"
    }
  }

  private func requestAccess(result: @escaping FlutterResult) {
    guard access == "needsPermission", !isRequestingAccess else {
      result(nil)
      return
    }
    isRequestingAccess = true
    let completion: EKEventStoreRequestAccessCompletionHandler = { [weak self] _, error in
      DispatchQueue.main.async {
        self?.isRequestingAccess = false
        if error != nil && self?.access == "needsPermission" {
          result(FlutterError(code: "calendar_access_failed", message: nil, details: nil))
        } else {
          result(nil)
        }
      }
    }
    if #available(macOS 14.0, *) {
      store.requestFullAccessToEvents(completion: completion)
    } else {
      store.requestAccess(to: .event, completion: completion)
    }
  }

  private func load(arguments: Any?, result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: NSNumber],
          let start = arguments["start"], let end = arguments["end"],
          start.int64Value < end.int64Value else {
      result(FlutterError(code: "calendar_invalid_range", message: nil, details: nil))
      return
    }

    queryQueue.async {
      let access = self.access
      let firstWeekday = (Calendar.autoupdatingCurrent.firstWeekday + 5) % 7 + 1
      guard access == "ready" else {
        DispatchQueue.main.async { result(["access": access, "firstWeekday": firstWeekday]) }
        return
      }

      let calendars = self.store.calendars(for: .event)
      let sources: [[String: Any]] = calendars.map { calendar in
        var source: [String: Any] = ["id": calendar.calendarIdentifier, "name": calendar.title, "account": calendar.source.title, "writable": calendar.allowsContentModifications, "availabilityMask": Int(calendar.supportedEventAvailabilities.rawValue)]
        if let color = calendar.color?.usingColorSpace(.sRGB) {
          source["color"] = 0xff000000 | Int((color.redComponent * 255).rounded()) << 16 | Int((color.greenComponent * 255).rounded()) << 8 | Int((color.blueComponent * 255).rounded())
        }
        return source
      }

      let from = Date(timeIntervalSince1970: start.doubleValue / 1000)
      let until = Date(timeIntervalSince1970: end.doubleValue / 1000)
      let predicate = self.store.predicateForEvents(withStart: from, end: until, calendars: nil)
      let items: [[String: Any]] = self.store.events(matching: predicate).compactMap { event in
        guard let startDate = event.startDate, let endDate = event.endDate, let calendar = event.calendar else { return nil }
        var item: [String: Any] = [
          "id": event.eventIdentifier ?? event.calendarItemIdentifier,
          "title": event.title ?? "",
          "start": Int64((startDate.timeIntervalSince1970 * 1000).rounded()),
          "end": Int64((endDate.timeIntervalSince1970 * 1000).rounded()),
          "allDay": event.isAllDay,
          "recurring": event.hasRecurrenceRules,
          "source": calendar.calendarIdentifier,
          "location": event.location ?? "",
          "notes": event.notes ?? "",
          "url": event.url?.absoluteString ?? "",
          "attendees": event.attendees?.compactMap(\.name) ?? [],
          "availability": event.availability.rawValue,
        ]
        if let alarms = event.alarms, !alarms.isEmpty {
          let offsets = alarms.compactMap { alarm -> Int? in
            guard alarm.type == .display, alarm.absoluteDate == nil, alarm.structuredLocation == nil,
                  alarm.relativeOffset <= 0, alarm.relativeOffset.truncatingRemainder(dividingBy: 60) == 0 else { return nil }
            return Int(-alarm.relativeOffset / 60)
          }
          if offsets.count == alarms.count {
            item["alerts"] = offsets.sorted()
          } else {
            item["customAlerts"] = true
          }
        }
        return item
      }

      var snapshot: [String: Any] = ["access": access, "firstWeekday": firstWeekday, "sources": sources, "events": items]
      if let defaultCalendar = self.store.defaultCalendarForNewEvents {
        snapshot["defaultSource"] = defaultCalendar.calendarIdentifier
      }
      DispatchQueue.main.async { result(snapshot) }
    }
  }

  private func parseEventText(arguments: Any?, result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: String], let input = arguments["text"], input.utf16.count <= 512,
          let detector = dateDetector else { return result(nil) }
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let fullRange = NSRange(text.startIndex..., in: text)
    guard let match = detector.matches(in: text, range: fullRange).last, let date = match.date,
          NSMaxRange(match.range) == fullRange.length, let matchedRange = Range(match.range, in: text) else { return result(nil) }

    var titleEnd = matchedRange.lowerBound
    var index = titleEnd
    while let space = text[index...].firstIndex(where: { $0.isWhitespace }) {
      let word = text[index..<space].lowercased().trimmingCharacters(in: .punctuationCharacters)
      if word.rangeOfCharacter(from: .decimalDigits) != nil || Self.dateWords.contains(word) { break }
      let suffix = text[space...].drop(while: { $0.isWhitespace })
      if suffix.isEmpty { break }
      let range = NSRange(suffix.startIndex..., in: text)
      if let shorter = detector.firstMatch(in: text, range: range), shorter.range == range,
         shorter.date == date, shorter.duration == match.duration {
        titleEnd = suffix.startIndex
      }
      index = suffix.startIndex
    }

    let title = text[..<titleEnd].trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: #"(?i)\s+(at|alle|ore)$"#, with: "", options: .regularExpression)
    result(["title": title, "start": Int64((date.timeIntervalSince1970 * 1000).rounded()), "duration": Int64((match.duration * 1000).rounded())])
  }

  private func write(method: String, arguments: Any?, result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: Any] else {
      result(FlutterError(code: "calendar_invalid_event", message: nil, details: nil))
      return
    }

    queryQueue.async {
      func fail(_ code: String) {
        DispatchQueue.main.async { result(FlutterError(code: code, message: nil, details: nil)) }
      }
      guard self.access == "ready" else { return fail("calendar_read_only") }

      let event: EKEvent
      if method == "create" {
        event = EKEvent(eventStore: self.store)
      } else {
        guard let id = arguments["id"] as? String,
              let originalSource = (arguments["originalSource"] ?? arguments["source"]) as? String,
              let calendar = self.store.calendar(withIdentifier: originalSource),
              calendar.allowsContentModifications,
              let originalStart = self.date(arguments["originalStart"]),
              let originalEnd = self.date(arguments["originalEnd"]),
              let original = self.occurrence(id: id, start: originalStart, end: originalEnd, calendar: calendar) else {
          return fail("calendar_event_changed")
        }
        event = original
      }

      do {
        if method == "delete" {
          try self.store.remove(event, span: .thisEvent, commit: true)
        } else {
          guard let source = arguments["source"] as? String,
                let calendar = self.store.calendar(withIdentifier: source),
                calendar.allowsContentModifications else { return fail("calendar_read_only") }
          guard let start = self.date(arguments["start"]) ?? event.startDate,
                let end = self.date(arguments["end"]) ?? event.endDate,
                start < end else { return fail("calendar_invalid_event") }
          let previousCalendar = event.calendar
          if previousCalendar?.calendarIdentifier != source {
            guard !event.hasRecurrenceRules else { return fail("calendar_invalid_event") }
            event.calendar = calendar
          }
          if let title = arguments["title"] as? String { event.title = title }
          if let allDay = arguments["allDay"] as? Bool { event.isAllDay = allDay }
          if let location = arguments["location"] as? String { event.location = location.isEmpty ? nil : location }
          if let notes = arguments["notes"] as? String { event.notes = notes.isEmpty ? nil : notes }
          if let url = arguments["url"] as? String { event.url = url.isEmpty ? nil : URL(string: url) }
          if let offsets = arguments["alerts"] as? [Int] {
            event.alarms = offsets.map { EKAlarm(relativeOffset: -Double($0) * 60) }
          } else if let minutes = arguments["alertMinutes"] as? NSNumber {
            event.alarms = [EKAlarm(relativeOffset: -minutes.doubleValue * 60)]
          } else if arguments["alertMinutes"] is NSNull {
            event.alarms = nil
          }
          if let rawValue = arguments["availability"] as? Int, (0...3).contains(rawValue),
             calendar.supportedEventAvailabilities.rawValue & (1 << rawValue) != 0,
             let availability = EKEventAvailability(rawValue: rawValue) {
            event.availability = availability
          }
          if let repeatName = arguments["repeat"] as? String, !event.hasRecurrenceRules {
            let frequencies: [String: EKRecurrenceFrequency] = ["daily": .daily, "weekly": .weekly, "monthly": .monthly, "yearly": .yearly]
            if let frequency = frequencies[repeatName] {
              event.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil))
            }
          }
          if method != "update" || arguments["start"] != nil {
            event.startDate = start
            event.endDate = end
          }
          try self.store.save(event, span: .thisEvent, commit: true)
        }
        DispatchQueue.main.async { result(nil) }
      } catch {
        fail("calendar_save_failed")
      }
    }
  }

  private func occurrence(id: String, start: Date, end: Date, calendar: EKCalendar) -> EKEvent? {
    let predicate = store.predicateForEvents(withStart: start.addingTimeInterval(-1), end: start.addingTimeInterval(1), calendars: [calendar])
    return store.events(matching: predicate).first { event in
      (event.eventIdentifier ?? event.calendarItemIdentifier) == id &&
        abs(event.startDate.timeIntervalSince(start)) < 0.001 &&
        abs(event.endDate.timeIntervalSince(end)) < 0.001
    }
  }

  private func date(_ value: Any?) -> Date? {
    guard let number = value as? NSNumber else { return nil }
    return Date(timeIntervalSince1970: number.doubleValue / 1000)
  }

}
