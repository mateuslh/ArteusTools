import Compression
import Foundation

/// Leitor mínimo de .zip (sem dependências), usado no iOS onde não há `ditto`.
/// Suporta entradas "stored" (0) e "deflate" (8) — o que o export do Instagram usa.
enum ZipReader {
    enum ZipError: Error { case invalid, unsupported(UInt16), corrupt(String) }

    /// Extrai todas as entradas cujo nome satisfaz `filter` para dentro de `dest`.
    static func extract(_ zip: URL, to dest: URL, filter: (String) -> Bool = { _ in true }) throws {
        let data = try Data(contentsOf: zip, options: .alwaysMapped)
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            func u16(_ o: Int) -> UInt16 { o + 2 <= bytes.count ? UInt16(bytes[o]) | UInt16(bytes[o + 1]) << 8 : 0 }
            func u32(_ o: Int) -> UInt32 { o + 4 <= bytes.count ? UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 : 0 }

            // Fim do diretório central (procura de trás para frente).
            var eocd = -1
            var i = bytes.count - 22
            let lowest = max(0, bytes.count - 22 - 65_535)
            while i >= lowest {
                if u32(i) == 0x0605_4b50 { eocd = i; break }
                i -= 1
            }
            guard eocd >= 0 else { throw ZipError.invalid }

            var count = Int(u16(eocd + 10))
            var cdOffset = Int(u32(eocd + 16))

            // ZIP64 (exports grandes, com fotos): usa o registro estendido.
            if count == 0xFFFF || cdOffset == 0xFFFF_FFFF, eocd >= 20, u32(eocd - 20) == 0x0706_4b50 {
                let z64 = Int(u32(eocd - 20 + 8))
                if u32(z64) == 0x0606_4b50 {
                    count = Int(u32(z64 + 32))
                    cdOffset = Int(u32(z64 + 48))
                }
            }

            var p = cdOffset
            for _ in 0..<count {
                guard u32(p) == 0x0201_4b50 else { throw ZipError.corrupt("diretório central") }
                let method = u16(p + 10)
                var compSize = Int(u32(p + 20))
                var size = Int(u32(p + 24))
                let nameLen = Int(u16(p + 28))
                let extraLen = Int(u16(p + 30))
                let commentLen = Int(u16(p + 32))
                var localOffset = Int(u32(p + 42))
                guard p + 46 + nameLen <= bytes.count else { throw ZipError.corrupt("nome") }
                let name = String(decoding: UnsafeBufferPointer(rebasing: bytes[(p + 46)..<(p + 46 + nameLen)]), as: UTF8.self)

                // Campo extra ZIP64 com tamanhos/offset de 64 bits.
                var e = p + 46 + nameLen
                let eEnd = e + extraLen
                while e + 4 <= eEnd {
                    let id = u16(e), len = Int(u16(e + 2))
                    if id == 0x0001 {
                        var q = e + 4
                        func u64(_ o: Int) -> Int { Int(u32(o)) | Int(u32(o + 4)) << 32 }
                        if size == 0xFFFF_FFFF { size = u64(q); q += 8 }
                        if compSize == 0xFFFF_FFFF { compSize = u64(q); q += 8 }
                        if localOffset == 0xFFFF_FFFF { localOffset = u64(q) }
                    }
                    e += 4 + len
                }
                p = eEnd + commentLen

                guard !name.hasSuffix("/"), !name.contains(".."), !name.hasPrefix("__MACOSX/"), filter(name) else { continue }
                guard u32(localOffset) == 0x0403_4b50 else { throw ZipError.corrupt(name) }
                let start = localOffset + 30 + Int(u16(localOffset + 26)) + Int(u16(localOffset + 28))
                guard start + compSize <= bytes.count else { throw ZipError.corrupt(name) }
                let src = UnsafeBufferPointer(rebasing: bytes[start..<(start + compSize)])

                let out: Data
                switch method {
                case 0: out = Data(src)
                case 8: out = try inflate(src, expected: size, name: name)
                default: throw ZipError.unsupported(method)
                }

                let target = dest.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try out.write(to: target)
            }
        }
    }

    /// Descompacta "raw deflate" (o `COMPRESSION_ZLIB` da Apple é deflate sem cabeçalho).
    private static func inflate(_ src: UnsafeBufferPointer<UInt8>, expected: Int, name: String) throws -> Data {
        if expected == 0 { return Data() }
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: expected)
        defer { dst.deallocate() }
        let n = compression_decode_buffer(dst, expected, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
        guard n == expected else { throw ZipError.corrupt(name) }
        return Data(bytes: dst, count: n)
    }
}
