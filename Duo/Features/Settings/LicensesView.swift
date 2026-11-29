import SwiftUI

/// Notices of the open-source code built into the app (required by its licence when the app is distributed).
struct LicensesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("SwiftSoup 2.14.5").font(.headline)
                Text("github.com/scinfu/SwiftSoup").font(.footnote).foregroundStyle(.secondary)
                Text(Self.swiftSoup)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            .padding(DS.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Открытый код")
        .navigationBarTitleDisplayMode(.inline)
    }

    static let swiftSoup = """
    The MIT License

    Copyright (c) 2009-2025 Jonathan Hedley <https://jsoup.org/>
    Copyright (c) 2016-2025 Nabil Chatbi (Swift port)

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated \
    documentation files (the "Software"), to deal in the Software without restriction, including without limitation \
    the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and \
    to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions \
    of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO \
    THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF \
    CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER \
    DEALINGS IN THE SOFTWARE.
    """
}
