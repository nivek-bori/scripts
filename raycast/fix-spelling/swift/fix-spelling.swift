import AppKit

guard let original = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) else {
    exit(EXIT_FAILURE)
}

let checker = NSSpellChecker.shared
let language = checker.language()
let documentTag = NSSpellChecker.uniqueSpellDocumentTag()
let text = NSMutableString(string: original)
var replacements: [(range: NSRange, word: String)] = []
var offset = 0

while offset < text.length {
    let range = checker.checkSpelling(
        of: original,
        startingAt: offset,
        language: language,
        wrap: false,
        inSpellDocumentWithTag: documentTag,
        wordCount: nil
    )
    guard range.location != NSNotFound, range.length > 0 else { break }
    offset = NSMaxRange(range)

    let suggestions = checker.guesses(
        forWordRange: range,
        in: original,
        language: language,
        inSpellDocumentWithTag: documentTag
    )
    if let correction = suggestions?.first {
        replacements.append((range, correction))
    }
}

checker.closeSpellDocument(withTag: documentTag)

for replacement in replacements.reversed() {
    text.replaceCharacters(in: replacement.range, with: replacement.word)
}

FileHandle.standardOutput.write(Data((text as String).utf8))
