import ARKit

enum MeshExporter {

    /// 모든 ARMeshAnchor를 월드 좌표로 변환해 하나의 OBJ 파일로 저장
    nonisolated static func exportOBJ(anchors: [ARMeshAnchor]) throws -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("LiDAR_\(timestamp()).obj")

        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        handle.write(Data("# LiDAR scan (meters)\n".utf8))

        var vertexOffset = 0
        for anchor in anchors {
            autoreleasepool {
                let geometry = anchor.geometry
                let vertexCount = geometry.vertices.count
                var text = String()
                text.reserveCapacity(vertexCount * 36)

                for i in 0..<vertexCount {
                    let v = readVertex(geometry.vertices, index: i)
                    let w = anchor.transform * SIMD4<Float>(v.x, v.y, v.z, 1)
                    text += "v \(w.x) \(w.y) \(w.z)\n"
                }

                let faces = geometry.faces
                for f in 0..<faces.count {
                    let a = readIndex(faces, at: f * 3 + 0) + vertexOffset + 1
                    let b = readIndex(faces, at: f * 3 + 1) + vertexOffset + 1
                    let c = readIndex(faces, at: f * 3 + 2) + vertexOffset + 1
                    text += "f \(a) \(b) \(c)\n"
                }

                handle.write(Data(text.utf8))
                vertexOffset += vertexCount
            }
        }
        return url
    }

    nonisolated private static func readVertex(_ source: ARGeometrySource, index: Int) -> SIMD3<Float> {
        let base = source.buffer.contents().advanced(by: source.offset + source.stride * index)
        let x = base.load(fromByteOffset: 0, as: Float.self)
        let y = base.load(fromByteOffset: 4, as: Float.self)
        let z = base.load(fromByteOffset: 8, as: Float.self)
        return SIMD3<Float>(x, y, z)
    }

    nonisolated private static func readIndex(_ element: ARGeometryElement, at i: Int) -> Int {
        let base = element.buffer.contents()
        if element.bytesPerIndex == 2 {
            return Int(base.load(fromByteOffset: i * 2, as: UInt16.self))
        }
        return Int(base.load(fromByteOffset: i * 4, as: UInt32.self))
    }

    nonisolated static func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f.string(from: Date())
    }
}
