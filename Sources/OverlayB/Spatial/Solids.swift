import AppKit
import SceneKit
import WingsuitCore

/// The basic solids objects are built from.
enum Solids {
  static func node(for part: SpatialModel.Part) -> SCNNode {
    let size = part.size
    let (width, height, depth) = (CGFloat(size.x), CGFloat(size.y), CGFloat(size.z))
    var stretch = SIMD3<Float>(1, 1, 1)
    let solid: SCNGeometry
    switch part.form {
    case .box:
      // Light catches a real edge.
      solid = SCNBox(
        width: width, height: height, length: depth,
        chamferRadius: min(width, height, depth) * 0.04)
    case .sphere:
      let sphere = SCNSphere(radius: 0.5)
      sphere.segmentCount = 64
      solid = sphere
      stretch = SIMD3(size)
    case .cylinder:
      let cylinder = SCNCylinder(radius: 0.5, height: 1)
      cylinder.radialSegmentCount = 64
      solid = cylinder
      stretch = SIMD3(size)
    case .cone:
      let cone = SCNCone(topRadius: 0, bottomRadius: 0.5, height: 1)
      cone.radialSegmentCount = 64
      solid = cone
      stretch = SIMD3(size)
    case .pyramid: solid = SCNPyramid(width: width, height: height, length: depth)
    case .capsule:
      let across = min(width, height)
      let capsule = SCNCapsule(capRadius: across / 2, height: height)
      capsule.radialSegmentCount = 48
      solid = capsule
      stretch = SIMD3(Float(width / across), 1, Float(depth / across))
    case .ring:
      let pipe = min(height, width / 2) / 2
      let ring = SCNTorus(ringRadius: width / 2 - pipe, pipeRadius: pipe)
      ring.ringSegmentCount = 72
      ring.pipeSegmentCount = 32
      solid = ring
      stretch = SIMD3(1, 1, Float(depth / width))
    case .tube:
      let tube = SCNTube(innerRadius: 0.36, outerRadius: 0.5, height: 1)
      tube.radialSegmentCount = 64
      solid = tube
      stretch = SIMD3(size)
    case .outline: solid = extruded(part)
    }
    solid.materials = [material(for: part)]
    let node = SCNNode()
    let body = SCNNode(geometry: solid)
    body.simdScale = stretch
    if part.form == .pyramid { body.simdPosition.y = -Float(height) / 2 }
    node.addChildNode(body)
    node.simdPosition = SIMD3(part.center)
    let turn = SIMD3<Float>(part.degrees * (.pi / 180))
    node.simdOrientation =
      simd_quatf(angle: turn.z, axis: SIMD3(0, 0, 1))
      * simd_quatf(angle: turn.y, axis: SIMD3(0, 1, 0))
      * simd_quatf(angle: turn.x, axis: SIMD3(1, 0, 0))
    return node
  }

  private static func extruded(_ part: SpatialModel.Part) -> SCNGeometry {
    let (xs, ys) = (part.points.map(\.x), part.points.map(\.y))
    let (left, right) = (xs.min() ?? 0, xs.max() ?? 1)
    let (bottom, top) = (ys.min() ?? 0, ys.max() ?? 1)
    let path = NSBezierPath()
    for (index, point) in part.points.enumerated() {
      let place = CGPoint(
        x: ((point.x - left) / max(right - left, 1e-9) - 0.5) * part.size.x,
        y: ((point.y - bottom) / max(top - bottom, 1e-9) - 0.5) * part.size.y)
      if index == 0 { path.move(to: place) } else { path.line(to: place) }
    }
    path.close()
    return SCNShape(path: path, extrusionDepth: part.size.z)
  }

  private static func material(for part: SpatialModel.Part) -> SCNMaterial {
    let material = SCNMaterial()
    material.lightingModel = .physicallyBased
    let color = part.color.rgba
    material.diffuse.contents = color.cgColor
    let (roughness, metalness): (Double, Double) =
      switch part.finish {
      case .matte: (0.72, 0)
      case .shiny: (0.22, 0)
      case .metal: (0.28, 1)
      case .glass: (0.08, 0)
      }
    material.roughness.contents = roughness
    material.metalness.contents = metalness
    if part.finish == .glass {
      material.transparency = 0.38
      material.transparencyMode = .dualLayer
      material.isDoubleSided = true
    }
    return material
  }

  /// The ball all solids fit into.
  static func ball(around nodes: [SCNNode]) -> (center: SIMD3<Float>, radius: Float) {
    var corners: [SIMD3<Float>] = []
    for node in nodes {
      for body in node.childNodes {
        guard let geometry = body.geometry else { continue }
        let (low, high) = (vector(geometry.boundingBox.min), vector(geometry.boundingBox.max))
        for index in 0..<8 {
          let corner = SIMD3(
            index & 1 == 0 ? low.x : high.x, index & 2 == 0 ? low.y : high.y,
            index & 4 == 0 ? low.z : high.z)
          corners.append(
            node.simdConvertPosition(body.simdConvertPosition(corner, to: node), to: nil))
        }
      }
    }
    guard let first = corners.first else { return (.zero, 1) }
    let low = corners.reduce(first) { simd_min($0, $1) }
    let high = corners.reduce(first) { simd_max($0, $1) }
    let center = (low + high) / 2
    let radius = corners.map { simd_distance($0, center) }.max() ?? 1
    return (center, max(radius, 1e-4))
  }

  private static func vector(_ point: SCNVector3) -> SIMD3<Float> {
    SIMD3(Float(point.x), Float(point.y), Float(point.z))
  }
}
