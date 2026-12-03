// Convert each stdin line from traditional to simplified Chinese (ICU "Hant-Hans"), one line out per line in.
// Used by build_examples.py so the app never loads the transliterator at runtime (~2.7 MB, ~26 ms).
import Foundation

let transform = StringTransform("Hant-Hans")
var out = ""
while let line = readLine(strippingNewline: true) {
    out += (line.applyingTransform(transform, reverse: false) ?? line) + "\n"
}
FileHandle.standardOutput.write(Data(out.utf8))
