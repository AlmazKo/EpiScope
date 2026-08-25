import Foundation

// Streams a .jsonl file line-by-line in bounded chunks, so callers parse and
// extract only what they need without ever holding the whole (multi-MB) file
// in memory. Each complete '\n'-terminated line is handed to `body` as its own
// Data; a trailing partial line (the writer mid-append, or a final record with
// no newline) is left unconsumed for the next incremental pass.
//
// Returns the absolute byte offset just past the last complete line — callers
// store it as their parse cursor and resume from there next time.
nonisolated enum JSONLReader {
    // Tool results legitimately run to hundreds of KB on one line. Past this
    // they are no longer a record anyone here can use — and because the cursor
    // only advances past complete lines, a single unterminated giant line
    // would be buffered whole and re-read from its start by every scanner, on
    // every 1 s tick, for as long as the writer keeps appending to it.
    static let maxLineBytes = 8 << 20

    // `Data.firstIndex(of:)` walks the bytes through Collection machinery, one
    // subscript at a time. That is what capped every transcript walk at ~30 MB/s
    // — the chart's 900 MB fold spent 31 s finding newlines before a single
    // record was decoded. memchr does the same search in the raw buffer.
    static func newlineIndex(in data: Data, from start: Data.Index) -> Data.Index? {
        guard start < data.endIndex else { return nil }
        let offset = data.distance(from: data.startIndex, to: start)
        let found: Int? = data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let base = bytes.baseAddress, bytes.count > offset else { return nil }
            let hit = memchr(base + offset, 0x0a, bytes.count - offset)
            guard let hit else { return nil }
            return UnsafePointer<UInt8>(hit.assumingMemoryBound(to: UInt8.self)) - base
        }
        guard let found else { return nil }
        return data.index(data.startIndex, offsetBy: found)
    }

    // Reads only the first complete record. Metadata migrations use this to
    // refresh provider provenance without turning an additive index-format
    // change into a full transcript rebuild.
    static func firstLine(at url: URL, chunkSize: Int = 64 << 10) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var buffer = Data()
        while buffer.count <= maxLineBytes,
              let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty {
            buffer.append(chunk)
            if let newline = newlineIndex(in: buffer, from: buffer.startIndex) {
                let line = Data(buffer[..<newline])
                return line.isEmpty || line.count > maxLineBytes ? nil : line
            }
        }
        return buffer.isEmpty || buffer.count > maxLineBytes ? nil : buffer
    }

    // Reads a bounded prefix until the first complete record accepted by
    // `predicate`. Provider metadata is usually a few records from the head,
    // but not necessarily the very first one. Keeping this separate from
    // `stream` lets one-time cache migrations stop immediately instead of
    // walking multi-gigabyte transcript bodies.
    static func firstLine(
        at url: URL,
        maxBytes: Int = 16 << 20,
        chunkSize: Int = 64 << 10,
        matching predicate: (Data) -> Bool
    ) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var buffer = Data()
        var bytesRead = 0
        var skippingLongLine = false
        while bytesRead < maxBytes,
              let chunk = try? handle.read(upToCount: min(chunkSize, maxBytes - bytesRead)),
              !chunk.isEmpty {
            bytesRead += chunk.count
            buffer.append(chunk)
            var index = buffer.startIndex
            while let newline = newlineIndex(in: buffer, from: index) {
                let after = buffer.index(after: newline)
                let line = buffer[index..<newline]
                if skippingLongLine {
                    skippingLongLine = false
                } else if !line.isEmpty, line.count <= maxLineBytes {
                    let data = Data(line)
                    if predicate(data) { return data }
                }
                index = after
            }
            buffer = index < buffer.endIndex ? Data(buffer[index...]) : Data()
            if buffer.count > maxLineBytes {
                buffer.removeAll(keepingCapacity: true)
                skippingLongLine = true
            }
        }
        return nil
    }

    static func stream(at url: URL, from offset: Int64 = 0,
                       chunkSize: Int = 1 << 18,
                       _ body: (Data) -> Void) -> Int64 {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return offset }
        defer { try? handle.close() }
        if offset > 0 { try? handle.seek(toOffset: UInt64(offset)) }

        var consumed = offset
        var buf = Data()
        // True while we are discarding the remainder of an over-long line.
        var skipping = false
        while autoreleasepool(invoking: { () -> Bool in
            guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                return false
            }
            buf.append(chunk)
            var idx = buf.startIndex
            while let nl = newlineIndex(in: buf, from: idx) {
                let after = buf.index(after: nl)
                let line = buf[idx..<nl]
                if skipping {
                    skipping = false          // the giant line ends here
                } else if !line.isEmpty, line.count <= maxLineBytes {
                    // The count check also catches a line whose newline
                    // arrived in the same chunk that took it over the cap, so
                    // the limit holds exactly rather than to within a chunk.
                    body(Data(line))
                }
                consumed += Int64(buf.distance(from: idx, to: after))
                idx = after
            }
            // Keep only the unparsed tail (partial line) for the next chunk.
            buf = idx < buf.endIndex ? Data(buf[idx...]) : Data()
            if buf.count > maxLineBytes {
                // Drop it and resume at the next newline. The cursor moves
                // with the discarded bytes so the next pass starts past them
                // instead of buffering the same line again.
                consumed += Int64(buf.count)
                buf = Data()
                skipping = true
            }
            return true
        }) {}
        return consumed
    }
}
