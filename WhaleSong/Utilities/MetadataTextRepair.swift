import Foundation

/// 字符串级元数据修复：只处理“编码被读错”的可疑文本。
///
/// 不解析标签、不写文件；把当前字符串按 Latin-1/CP1252 还原成字节，
/// 再尝试 UTF-8、GB18030、Big5、Shift-JIS，只有候选明显更像正常文本时才替换。
enum MetadataTextRepair {
    private static let gb18030 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
    )
    private static let big5 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)
        )
    )

    /// 混在中文里的合法标点；其它非 ASCII 符号（数学符号、注音符号等）
    /// 通常意味着候选解码结果是假阳性，不能采用。
    private static let allowedPunctuation: Set<Unicode.Scalar> = [
        "，", "。", "！", "？", "、", "：", "；",
        "（", "）", "《", "》", "「", "」", "『", "』",
        "“", "”", "‘", "’", "—", "…", "·", "～", "・",
        "／", "＼", "－", "＋", "＝", "＆", "％", "＃", "＠", "　"
    ]

    /// 元数据里常见汉字，用来区分“解出来是中文”和“碰巧解出几个生僻字”。
    private static let commonHanzi: Set<Character> = Set(
        "的一是不了在人有我他她它这那为之大来以个中上们到说国和地也子时道出而要于就下得可你年生自会好家十用发天如然作方成者多日都三小军二无同么经法当起与看学进种将还分此心前面又定见只主没公从已工最关手间问很两最"
    )

    /// 修复一个字符串；没有足够把握时原样返回。
    ///
    /// 只有占位符、没有任何可恢复内容的字段返回空字符串，
    /// 让界面回退到「未知专辑 / 未知艺术家」而不是显示一排问号。
    static func repair(_ value: String) -> String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if isIrrecoverablePlaceholder(text) { return "" }
        guard !text.isEmpty,
              !text.contains("\u{FFFD}"),
              !containsEastAsian(text),
              hasNonASCIIRun(text, minLength: 2)
        else { return value }

        let currentQuality = quality(text)
        var best: String?
        var bestQuality = currentQuality

        for candidate in candidates(from: text) {
            guard isPlausible(candidate) else { continue }
            let candidateQuality = quality(candidate)
            if candidateQuality >= bestQuality + 1.5 {
                best = candidate
                bestQuality = candidateQuality
            }
        }
        return best ?? value
    }

    private static func isIrrecoverablePlaceholder(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let characters = Array(text)
        let placeholderOnly = characters.allSatisfy {
            $0 == "?" || $0 == "？" || $0 == "\u{FFFD}" || $0.isWhitespace
        }
        if placeholderOnly {
            return characters.count >= 2 || text.contains("\u{FFFD}")
        }
        let withoutReplacement = text.replacingOccurrences(of: "锟斤拷", with: "")
        return text.contains("锟斤拷")
            && withoutReplacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - 候选解码

    private static func candidates(from value: String) -> [String] {
        var results: [String] = []
        var frontier = [value]

        // 最多两轮：既覆盖 GBK/CP1252 错读，也覆盖“UTF-8 被读成 Latin-1 后再读错”的双重 mojibake。
        for _ in 0..<2 {
            var nextFrontier: [String] = []
            for text in frontier {
                for candidate in decodeOnce(text) {
                    if !results.contains(candidate) { results.append(candidate) }
                    if !containsEastAsian(candidate) { nextFrontier.append(candidate) }
                }
            }
            frontier = nextFrontier
            if frontier.isEmpty { break }
        }
        return results
    }

    private static func decodeOnce(_ value: String) -> [String] {
        var byteCandidates: [Data] = []
        if let data = value.data(using: .isoLatin1) { byteCandidates.append(data) }
        if let data = value.data(using: .windowsCP1252), !byteCandidates.contains(data) {
            byteCandidates.append(data)
        }

        let encodings: [String.Encoding] = [.utf8, gb18030, big5, .shiftJIS]
        var results: [String] = []
        for data in byteCandidates {
            for encoding in encodings {
                guard let decoded = String(data: data, encoding: encoding),
                      decoded != value,
                      !decoded.isEmpty,
                      !decoded.unicodeScalars.contains(where: { isControl($0) })
                else { continue }
                if !results.contains(decoded) { results.append(decoded) }
            }
        }
        return results
    }

    // MARK: - 可信度

    private static func isPlausible(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard !scalars.isEmpty else { return false }
        // ASCII 前缀/后缀（www.、Hins my way、(silence)）不参与语言比例，
        // 只看真正可能被编码错读的非 ASCII 部分。
        let nonASCII = scalars.filter { $0.value > 0x7F }
        guard !nonASCII.isEmpty else { return false }
        let eastAsian = nonASCII.filter(isEastAsian).count
        let ratio = Double(eastAsian) / Double(nonASCII.count)
        guard eastAsian >= 2 || (eastAsian == 1 && nonASCII.count == 1) else { return false }
        guard ratio >= 0.5 else { return false }
        if scalars.contains(where: { $0.value == 0xFFFD || isControl($0) || isPrivateUse($0) }) {
            return false
        }
        // Big5/GBK 假阳性经常混入 ∫、ㄓ 这类非中文符号；合法中文标点除外。
        if nonASCII.contains(where: { !isEastAsian($0) && !allowedPunctuation.contains($0) }) {
            return false
        }
        return scalars.contains { commonHanzi.contains(Character($0)) } || eastAsian >= 2
    }

    private static func quality(_ text: String) -> Double {
        // 只比较非 ASCII 部分，避免长英文前缀把分数稀释掉。
        let scalars = text.unicodeScalars.filter { $0.value > 0x7F }
        guard !scalars.isEmpty else { return 0 }
        var score = 0
        for scalar in scalars {
            if isKana(scalar) || isHangul(scalar) {
                score += 6
            } else if isCJK(scalar) {
                score += 4
                if commonHanzi.contains(Character(scalar)) { score += 2 }
            } else if scalar.value == 0xFFFD || isControl(scalar) || isPrivateUse(scalar) {
                score -= 20
            } else if scalar.value < 0x80 {
                score += scalar.properties.isAlphabetic || scalar.properties.numericType != nil || scalar == " " ? 1 : 0
            } else {
                score -= 2
            }
        }
        return Double(score) / Double(scalars.count)
    }

    /// 正常外文名字里的 `ö`、`ü`、`é` 通常是孤立字符；
    /// mojibake 则是一整段连续的非 ASCII 字节。至少两个连续字符才尝试修复。
    private static func hasNonASCIIRun(_ text: String, minLength: Int) -> Bool {
        var run = 0
        for scalar in text.unicodeScalars {
            if scalar.value > 0x7F {
                run += 1
                if run >= minLength { return true }
            } else {
                run = 0
            }
        }
        return false
    }

    private static func containsEastAsian(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isEastAsian)
    }

    private static func isEastAsian(_ scalar: Unicode.Scalar) -> Bool {
        isCJK(scalar) || isKana(scalar) || isHangul(scalar)
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
            true
        default:
            false
        }
    }

    private static func isKana(_ scalar: Unicode.Scalar) -> Bool {
        (0x3040...0x30FF).contains(scalar.value)
    }

    private static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        (0xAC00...0xD7AF).contains(scalar.value)
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
    }

    private static func isPrivateUse(_ scalar: Unicode.Scalar) -> Bool {
        (0xE000...0xF8FF).contains(scalar.value)
    }
}
