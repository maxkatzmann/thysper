import AppKit
import os

/// View controller for the floating dictation panel.
///
/// Layout:
///   ┌─────────────────────────────────────┐
///   │  [waveform icon]  text…             │
///   │  🌐/Right⌘=commit · Esc=cancel      │
///   └─────────────────────────────────────┘
final class DictationViewController: NSViewController {

  private let log = Logger(subsystem: "com.thysper", category: "DictationVC")

  // Injected by DictationCoordinator
  weak var coordinator: DictationCoordinator?

  // The user-editable text view
  private let scrollView = NSScrollView()
  private let textView = NSTextView()
  private let hintLabel = NSTextField(labelWithString: "")
  private let languageBadge = NSTextField(labelWithString: "")

  private static func hintAttributedString(showTab: Bool = false) -> NSAttributedString {
    let key = HotkeyKey.stored
    let font = NSFont.systemFont(ofSize: 11)
    let color = NSColor.secondaryLabelColor
    let para = NSMutableParagraphStyle()
    para.alignment = .right
    let baseAttrs: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: color, .paragraphStyle: para,
    ]

    func symbolAttachment(_ name: String) -> NSAttributedString {
      let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
      guard
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
          .withSymbolConfiguration(cfg)
      else {
        return NSAttributedString(string: name, attributes: baseAttrs)
      }
      let att = NSTextAttachment()
      att.image = img
      att.bounds = CGRect(x: 0, y: -2, width: img.size.width, height: img.size.height)
      return NSAttributedString(attachment: att)
    }

    let result = NSMutableAttributedString()
    result.append(symbolAttachment(key.sfSymbolName))
    result.append(NSAttributedString(string: " Commit  ·  ", attributes: baseAttrs))
    result.append(symbolAttachment("escape"))
    result.append(NSAttributedString(string: " Cancel", attributes: baseAttrs))
    if showTab {
      result.append(NSAttributedString(string: "  ·  ⇥ Language", attributes: baseAttrs))
    }
    // Apply paragraph style over the whole string — must be done after
    // assembly because NSTextAttachment runs don't inherit it automatically.
    result.addAttribute(
      .paragraphStyle, value: para,
      range: NSRange(location: 0, length: result.length))
    return result
  }

  // Tracks the last range that speech wrote so we can replace partial results
  private var speechRange: NSRange = NSRange(location: 0, length: 0)
  private var lastPartialText: String = ""
  /// After a commit (or user edit), suppress speech insertions briefly so the model
  /// can't re-emit the just-committed utterance into the wrong position.
  private var suppressSpeechUntil: Date = .distantPast
  /// Prevents our own setSelectedRange calls from being interpreted as user cursor moves.
  private var ignoringSelectionChange = false
  /// When true, the first character of every partial in the current segment is lowercased
  /// because the segment starts mid-sentence (no sentence-ending punct before the anchor).
  private var shouldDecapitalizeCurrentSegment = false

  /// All text currently in the text view.
  var currentText: String { textView.string }

  // MARK: - View lifecycle

  override func loadView() {
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 80))
    container.wantsLayer = true
    view = container

    // Liquid Glass background — sits behind all other subviews.
    let fx = NSVisualEffectView(frame: container.bounds)
    fx.material = .hudWindow
    fx.blendingMode = .behindWindow
    fx.state = .active
    fx.autoresizingMask = [.width, .height]
    container.addSubview(fx)

    setupTextView()
    setupHintLabel()
    setupLanguageBadge()
    setupLayout()
  }

  private static let textFont = NSFont.systemFont(ofSize: 20, weight: .regular)
  private var baseTextAttributes: [NSAttributedString.Key: Any] {
    [.font: Self.textFont, .foregroundColor: NSColor.labelColor]
  }

  private func setupTextView() {
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.translatesAutoresizingMaskIntoConstraints = false

    textView.isEditable = true
    textView.isRichText = false
    textView.drawsBackground = false
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.containerSize = NSSize(
      width: 580, height: CGFloat.greatestFiniteMagnitude)
    textView.textContainerInset = NSSize(width: 8, height: 10)
    // Pin typingAttributes so both speech-inserted and user-typed text share identical styling.
    textView.typingAttributes = baseTextAttributes
    textView.defaultParagraphStyle = NSParagraphStyle.default
    textView.delegate = self

    scrollView.documentView = textView
    view.addSubview(scrollView)
  }

  private func setupHintLabel() {
    hintLabel.font = NSFont.systemFont(ofSize: 11)
    hintLabel.textColor = NSColor.secondaryLabelColor
    hintLabel.alignment = .right
    hintLabel.attributedStringValue = DictationViewController.hintAttributedString(showTab: false)
    hintLabel.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(hintLabel)
  }

  private func setupLanguageBadge() {
    languageBadge.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
    languageBadge.textColor = NSColor.secondaryLabelColor
    languageBadge.alignment = .left
    languageBadge.isHidden = true
    languageBadge.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(languageBadge)
  }

  private func setupLayout() {
    NSLayoutConstraint.activate([
      scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
      scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
      scrollView.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
      scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
      scrollView.heightAnchor.constraint(lessThanOrEqualToConstant: 280),

      // Bottom bar: language badge left, hint right, both on the same baseline row.
      languageBadge.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
      languageBadge.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 2),
      languageBadge.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),

      hintLabel.leadingAnchor.constraint(equalTo: languageBadge.trailingAnchor, constant: 4),
      hintLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
      hintLabel.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 2),
      hintLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
    ])
  }

  override func viewDidAppear() {
    super.viewDidAppear()
    view.window?.makeFirstResponder(textView)
  }

  // MARK: - Speech transcription

  /// Called by SpeechEngine with each partial/final result.
  /// Replaces the previous partial result with the new text.
  func append(transcription text: String, locale: Locale) {
    guard !text.isEmpty else { return }

    let suppressed = Date() <= suppressSpeechUntil
    let suppressRemaining = suppressSpeechUntil.timeIntervalSinceNow
    log.debug(
      "append: text='\(text)' speechRange={\(self.speechRange.location),\(self.speechRange.length)} suppressed=\(suppressed) suppressRemaining=\(String(format: "%.2f", suppressRemaining))s"
    )

    // Suppress re-emissions from the model for a brief window after a commit or user edit.
    guard !suppressed else {
      log.debug("append: SUPPRESSED — advancing anchor to end")
      speechRange = NSRange(location: textView.textStorage!.length, length: 0)
      shouldDecapitalizeCurrentSegment = false
      return
    }

    // On the first partial of a new segment, decide whether to fix mid-sentence capitalisation.
    // SpeechAnalyzer always capitalises the first word of a fresh session, even when the user is
    // continuing a sentence. We lower-case it when the preceding context is not a sentence end.
    if speechRange.length == 0 {
      shouldDecapitalizeCurrentSegment = needsDecapitalization(at: speechRange.location, locale: locale)
    }

    let effectiveText: String
    if shouldDecapitalizeCurrentSegment, let first = text.unicodeScalars.first {
      let lowered = String(first).lowercased()
      effectiveText = lowered + text.dropFirst()
    } else {
      effectiveText = text
    }

    let storage = textView.textStorage!
    // Replace the last partial (tracked by speechRange) with the new text,
    // using explicit attributes so speech text always matches user-typed text.
    let attrStr = NSAttributedString(string: effectiveText, attributes: baseTextAttributes)
    // Guard the whole mutation block so that selection-change notifications fired
    // by replaceCharacters / setSelectedRange don't trigger a spurious re-anchor.
    ignoringSelectionChange = true
    storage.replaceCharacters(in: speechRange, with: attrStr)
    let newLength = effectiveText.utf16.count
    let newLocation = speechRange.location + newLength
    speechRange = NSRange(location: speechRange.location, length: newLength)

    // Scroll to end
    let endRange = NSRange(location: storage.length, length: 0)
    textView.scrollRangeToVisible(endRange)
    textView.setSelectedRange(NSRange(location: newLocation, length: 0))
    ignoringSelectionChange = false

    log.debug(
      "append: WROTE text='\(effectiveText)' at {\(self.speechRange.location),\(attrStr.length)} storageLen=\(storage.length)"
    )
    lastPartialText = effectiveText
    updateHeight()
  }

  /// Returns true when the first word of a new segment should be lowercased.
  /// Criteria: the character before `anchor` (ignoring trailing whitespace) is not a
  /// sentence-ending punctuation, AND the locale does not capitalize common nouns (German).
  private func needsDecapitalization(at anchor: Int, locale: Locale) -> Bool {
    // German (and Luxembourgish) capitalize all nouns — do not interfere.
    let langCode = locale.language.languageCode?.identifier ?? ""
    guard langCode != "de", langCode != "lb" else { return false }

    let str = textView.string as NSString
    guard anchor > 0 else { return false }

    // Walk backwards from anchor, skipping whitespace.
    var i = anchor - 1
    while i >= 0 {
      let c = str.character(at: i)
      if c == 0x0020 /* space */ || c == 0x0009 /* tab */ { i -= 1; continue }
      break
    }
    guard i >= 0 else { return false }

    // Sentence-ending characters — keep capitalisation after these.
    let sentenceEnders: Set<unichar> = [
      0x002E, // .
      0x0021, // !
      0x003F, // ?
      0x2026, // …
      0x000A, // newline
      0x000D, // carriage return
    ]
    return !sentenceEnders.contains(str.character(at: i))
  }

  /// Call when a final transcript segment is confirmed — advances the write cursor.
  /// If `addTrailingSpace` is true, appends a space so the next segment starts fresh.
  func commitPartial(addTrailingSpace: Bool = false) {
    let storage = textView.textStorage!
    let beforeText = storage.string
    var loc = speechRange.location + speechRange.length

    if addTrailingSpace && loc == storage.length {
      let lastChar = loc > 0 ? (storage.string as NSString).character(at: loc - 1) : 0
      let needsSpace =
        lastChar != 0x20 /* space */ && lastChar != 0x0A /* newline */ && lastChar != 0
      if needsSpace {
        let spaceAttr = NSAttributedString(string: " ", attributes: baseTextAttributes)
        storage.replaceCharacters(in: NSRange(location: loc, length: 0), with: spaceAttr)
        loc += 1
      }
    }

    log.info("commitPartial: committing '\(beforeText)' newAnchor=\(loc) suppressUntil=+0.4s")
    speechRange = NSRange(location: loc, length: 0)
    lastPartialText = ""
    shouldDecapitalizeCurrentSegment = false
    suppressSpeechUntil = Date().addingTimeInterval(0.4)
    ignoringSelectionChange = true
    textView.setSelectedRange(NSRange(location: loc, length: 0))
    ignoringSelectionChange = false
  }

  // MARK: - Height management

  private func updateHeight() {
    guard let lm = textView.layoutManager, let tc = textView.textContainer else { return }
    lm.ensureLayout(for: tc)
    let textHeight = lm.usedRect(for: tc).height
    let total = textHeight + textView.textContainerInset.height * 2 + 8 + 20  // + hint label
    (view.window as? DictationPanel)?.resizeToFit(contentHeight: max(total, 80))
  }

  // MARK: - Listening state

  /// Updates the listening indicator (insertion point color).
  func setListening(_ listening: Bool) {
    textView.insertionPointColor = listening ? .systemRed : .systemBlue
  }

  /// Rebuilds the hint label; pass showTab: true when ≥2 languages are enabled.
  func setHint(showTab: Bool) {
    hintLabel.attributedStringValue = DictationViewController.hintAttributedString(showTab: showTab)
  }

  // MARK: - Keyboard handling

  /// Escape via the standard AppKit action message (sent before keyDown).
  override func cancelOperation(_ sender: Any?) {
    coordinator?.cancelPanel()
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {  // Escape — belt-and-suspenders
      coordinator?.cancelPanel()
    } else {
      super.keyDown(with: event)
    }
  }

  /// Shows a 2-letter language code badge in the top-right corner.
  /// Pass nil to hide it.
  func setLanguageBadge(_ code: String?) {
    if let code {
      languageBadge.stringValue = code
      languageBadge.isHidden = false
      // Brief pop animation.
      languageBadge.layer?.removeAllAnimations()
      let anim = CAKeyframeAnimation(keyPath: "transform.scale")
      anim.values = [1.0, 1.4, 1.0]
      anim.duration = 0.22
      languageBadge.layer?.add(anim, forKey: "pop")
    } else {
      languageBadge.isHidden = true
    }
  }
}

// MARK: - NSTextViewDelegate

extension DictationViewController: NSTextViewDelegate {
  func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    if commandSelector == #selector(NSResponder.insertTab(_:)) {
      coordinator?.switchLanguage()
      return true  // Consume — don't insert a tab character.
    }
    return false
  }

  func textViewDidChangeSelection(_ notification: Notification) {
    guard !ignoringSelectionChange else { return }
    // User moved the cursor — re-anchor speech to the new position.
    let cursor = textView.selectedRange().location
    let currentSpeechEnd = speechRange.location + speechRange.length
    guard cursor != currentSpeechEnd else { return }
    log.info(
      "textViewDidChangeSelection: cursor=\(cursor) ≠ speechEnd=\(currentSpeechEnd) → re-anchor, reset ASR session"
    )
    speechRange = NSRange(location: cursor, length: 0)
    lastPartialText = ""
    shouldDecapitalizeCurrentSegment = false
    suppressSpeechUntil = Date().addingTimeInterval(0.3)
    coordinator?.userDidType()
  }

  func textDidChange(_ notification: Notification) {
    let selectionEnd = textView.selectedRange().location
    let prevSpeechEnd = speechRange.location + speechRange.length
    if selectionEnd > prevSpeechEnd {
      log.info(
        "textDidChange: cursor=\(selectionEnd) > speechEnd=\(prevSpeechEnd) → re-anchor, suppress +0.5s, reset ASR session"
      )
      speechRange = NSRange(location: selectionEnd, length: 0)
      lastPartialText = ""
      shouldDecapitalizeCurrentSegment = false
      suppressSpeechUntil = Date().addingTimeInterval(0.5)
      // Reset the ASR session so the model's accumulated context for the old
      // utterance is gone — prevents re-emission of the old partial after the
      // suppression window expires.
      coordinator?.userDidType()
    } else {
      log.debug("textDidChange: cursor=\(selectionEnd) speechEnd=\(prevSpeechEnd) (no re-anchor)")
    }
    // Re-apply base attributes to the full string so user-typed text (which may inherit
    // wrong attributes from adjacent speech runs) always looks uniform.
    let storage = textView.textStorage!
    ignoringSelectionChange = true
    storage.setAttributes(baseTextAttributes, range: NSRange(location: 0, length: storage.length))
    ignoringSelectionChange = false
    // Restore typingAttributes so the *next* character typed is also correct.
    textView.typingAttributes = baseTextAttributes
    updateHeight()
  }
}
