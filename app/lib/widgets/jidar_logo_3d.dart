import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Colour palette for the procedural 3D Jidar mark. Derived from the theme so
/// the mark follows the light gold tile / dark shield identity in both modes.
@immutable
class JidarLogoPalette {
  const JidarLogoPalette({
    required this.tileBase,
    required this.tileHighlight,
    required this.tileDeep,
    required this.bezelBase,
    required this.bezelHighlight,
    required this.bezelDeep,
    required this.frameBase,
    required this.frameHighlight,
    required this.frameDeep,
    required this.fieldBase,
    required this.fieldHighlight,
    required this.fieldDeep,
    required this.crestBase,
    required this.crestHighlight,
    required this.crestDeep,
    required this.guide,
    required this.label,
    required this.glow,
    required this.shadow,
  });

  final Color tileBase;
  final Color tileHighlight;
  final Color tileDeep;
  final Color bezelBase;
  final Color bezelHighlight;
  final Color bezelDeep;
  final Color frameBase;
  final Color frameHighlight;
  final Color frameDeep;
  final Color fieldBase;
  final Color fieldHighlight;
  final Color fieldDeep;
  final Color crestBase;
  final Color crestHighlight;
  final Color crestDeep;
  final Color guide;
  final Color label;
  final Color glow;
  final Color shadow;

  factory JidarLogoPalette.fromTheme(
    JidarTokens tokens,
    ColorScheme scheme,
    Brightness brightness,
  ) {
    final dark = brightness == Brightness.dark;
    Color mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

    if (!dark) {
      final tileBase = tokens.brandMarkBackground;
      final tileHighlight = tokens.brandMarkHighlight;
      final tileDeep = mix(tokens.brandMarkBackground, jidarEspresso, 0.2);
      final frameBase = tokens.brandMarkForeground;
      final frameHighlight = mix(
        tokens.brandMarkForeground,
        tokens.brandMarkHighlight,
        0.55,
      );
      final frameDeep = mix(tokens.brandMarkForeground, jidarBlack, 0.36);
      return JidarLogoPalette(
        tileBase: tileBase,
        tileHighlight: tileHighlight,
        tileDeep: tileDeep,
        bezelBase: tileHighlight,
        bezelHighlight: mix(tileHighlight, jidarWhite, 0.48),
        bezelDeep: mix(tileHighlight, jidarGoldDark, 0.18),
        frameBase: frameBase,
        frameHighlight: frameHighlight,
        frameDeep: frameDeep,
        fieldBase: mix(tileBase, jidarGoldDark, 0.1),
        fieldHighlight: mix(tileHighlight, tileBase, 0.45),
        fieldDeep: mix(tileBase, jidarEspresso, 0.18),
        crestBase: frameBase,
        crestHighlight: frameHighlight,
        crestDeep: frameDeep,
        guide: mix(tokens.brandMarkBackground, jidarGoldDark, 0.25),
        label: scheme.onSurfaceVariant,
        glow: tokens.brandMarkBackground,
        shadow: const Color(0xFF1A1208),
      );
    }

    final tileBase = tokens.brandMarkBackground;
    final tileHighlight = tokens.brandMarkHighlight;
    final tileDeep = mix(tokens.brandMarkBackground, jidarBlack, 0.4);
    final gold = tokens.brandMarkForeground;
    final goldHighlight = mix(gold, jidarWhite, 0.5);
    final goldDeep = mix(gold, jidarBlack, 0.34);
    return JidarLogoPalette(
      tileBase: tileBase,
      tileHighlight: tileHighlight,
      tileDeep: tileDeep,
      bezelBase: gold,
      bezelHighlight: goldHighlight,
      bezelDeep: goldDeep,
      frameBase: gold,
      frameHighlight: goldHighlight,
      frameDeep: goldDeep,
      fieldBase: mix(tileHighlight, tileBase, 0.35),
      fieldHighlight: mix(tileHighlight, gold, 0.28),
      fieldDeep: mix(tileBase, jidarBlack, 0.3),
      crestBase: gold,
      crestHighlight: goldHighlight,
      crestDeep: goldDeep,
      guide: mix(gold, tileBase, 0.3),
      label: scheme.onSurfaceVariant,
      glow: gold,
      shadow: const Color(0xFF000000),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is JidarLogoPalette &&
        other.tileBase == tileBase &&
        other.tileHighlight == tileHighlight &&
        other.tileDeep == tileDeep &&
        other.bezelBase == bezelBase &&
        other.bezelHighlight == bezelHighlight &&
        other.bezelDeep == bezelDeep &&
        other.frameBase == frameBase &&
        other.frameHighlight == frameHighlight &&
        other.frameDeep == frameDeep &&
        other.fieldBase == fieldBase &&
        other.fieldHighlight == fieldHighlight &&
        other.fieldDeep == fieldDeep &&
        other.crestBase == crestBase &&
        other.crestHighlight == crestHighlight &&
        other.crestDeep == crestDeep &&
        other.guide == guide &&
        other.label == label &&
        other.glow == glow &&
        other.shadow == shadow;
  }

  @override
  int get hashCode => Object.hash(
    tileBase,
    tileHighlight,
    tileDeep,
    bezelBase,
    bezelHighlight,
    bezelDeep,
    frameBase,
    frameHighlight,
    frameDeep,
    fieldBase,
    fieldHighlight,
    fieldDeep,
    crestBase,
    crestHighlight,
    crestDeep,
    guide,
    label,
    glow,
    shadow,
  );
}

/// Exploded-view displacement for one component of the 3D mark.
class JidarLayerOffset {
  const JidarLayerOffset(this.dx, this.dy, this.dz);

  final double dx;
  final double dy;
  final double dz;
}

/// Public geometry description of the five components of the Jidar mark.
class JidarLogo3DGeometry {
  static const List<String> layerNames = [
    'Tile base',
    'Tile bezel',
    'Shield frame',
    'Shield field',
    'Core crest',
  ];

  /// How far each layer has moved from the assembled mark at [progress].
  static List<JidarLayerOffset> offsetsFor(double progress) {
    final p = progress.clamp(0.0, 1.0).toDouble();
    return [
      JidarLayerOffset(-0.10 * p, -0.06 * p, -1.00 * p),
      JidarLayerOffset(-0.04 * p, -0.02 * p, -0.36 * p),
      JidarLayerOffset(0.02 * p, 0.02 * p, 0.16 * p),
      JidarLayerOffset(0.10 * p, 0.12 * p, 0.72 * p),
      JidarLayerOffset(0.20 * p, 0.26 * p, 1.40 * p),
    ];
  }
}

class _V3 {
  const _V3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  _V3 operator +(_V3 o) => _V3(x + o.x, y + o.y, z + o.z);

  _V3 operator -(_V3 o) => _V3(x - o.x, y - o.y, z - o.z);

  double dot(_V3 o) => x * o.x + y * o.y + z * o.z;
}

enum _FaceKind { front, bevel, side, inner, back }

class _Mat {
  const _Mat(this.base, this.highlight, this.deep, this.specular);

  final Color base;
  final Color highlight;
  final Color deep;
  final double specular;
}

class _ModelFace {
  const _ModelFace(this.points, this.kind, this.mat);

  final List<_V3> points;
  final _FaceKind kind;
  final _Mat mat;
}

class _ProjectedFace {
  _ProjectedFace({
    required this.points,
    required this.depth,
    required this.normal,
    required this.kind,
    required this.mat,
  });

  final List<Offset> points;
  final double depth;
  final _V3 normal;
  final _FaceKind kind;
  final _Mat mat;
}

List<Offset> _scaleOutline(List<Offset> outline, double scale) {
  if (scale == 1.0) return outline;
  return [for (final p in outline) Offset(p.dx * scale, p.dy * scale)];
}

List<Offset> _roundedRectOutline(
  double half,
  double radius, {
  int segments = 6,
}) {
  final points = <Offset>[];
  final core = half - radius;
  final corners = <(double, double, double)>[
    (core, -core, -math.pi / 2),
    (core, core, 0),
    (-core, core, math.pi / 2),
    (-core, -core, math.pi),
  ];
  for (final (cx, cy, start) in corners) {
    for (var i = 0; i <= segments; i++) {
      final angle = start + (math.pi / 2) * i / segments;
      points.add(
        Offset(cx + radius * math.cos(angle), cy + radius * math.sin(angle)),
      );
    }
  }
  return points;
}

void _sampleCubic(
  List<Offset> out,
  Offset p0,
  Offset c1,
  Offset c2,
  Offset p3, {
  int segments = 7,
}) {
  for (var i = 1; i <= segments; i++) {
    final t = i / segments;
    final mt = 1 - t;
    final x =
        mt * mt * mt * p0.dx +
        3 * mt * mt * t * c1.dx +
        3 * mt * t * t * c2.dx +
        t * t * t * p3.dx;
    final y =
        mt * mt * mt * p0.dy +
        3 * mt * mt * t * c1.dy +
        3 * mt * t * t * c2.dy +
        t * t * t * p3.dy;
    out.add(Offset(x, y));
  }
}

List<Offset> _shieldOutline() {
  const bottom = Offset(0, -0.92);
  const rightSide = Offset(0.64, 0.14);
  const rightShoulder = Offset(0.64, 0.58);
  const topPeak = Offset(0, 0.86);
  const leftShoulder = Offset(-0.64, 0.58);
  const leftSide = Offset(-0.64, 0.14);

  final points = <Offset>[bottom];
  _sampleCubic(
    points,
    bottom,
    const Offset(0.32, -0.62),
    const Offset(0.64, -0.28),
    rightSide,
  );
  points.add(rightShoulder);
  _sampleCubic(
    points,
    rightShoulder,
    const Offset(0.64, 0.7),
    const Offset(0.28, 0.82),
    topPeak,
  );
  _sampleCubic(
    points,
    topPeak,
    const Offset(-0.28, 0.82),
    const Offset(-0.64, 0.7),
    leftShoulder,
  );
  points.add(leftSide);
  _sampleCubic(
    points,
    leftSide,
    const Offset(-0.64, -0.28),
    const Offset(-0.32, -0.62),
    bottom,
  );
  points.removeLast();
  return points;
}

List<_ModelFace> _solidFaces(
  List<Offset> outline,
  double zBack,
  double zFront,
  double bevelInset,
  _Mat mat,
) {
  final faces = <_ModelFace>[];
  final n = outline.length;
  final chamfer = math.min((zFront - zBack) * 0.4, 0.05);
  final zEdge = zFront - chamfer;
  final top = _scaleOutline(outline, 1 - bevelInset);

  for (var i = 0; i < n; i++) {
    final j = (i + 1) % n;
    final p = outline[i];
    final q = outline[j];
    final tp = top[i];
    final tq = top[j];
    faces.add(
      _ModelFace(
        [
          _V3(p.dx, p.dy, zBack),
          _V3(q.dx, q.dy, zBack),
          _V3(q.dx, q.dy, zEdge),
          _V3(p.dx, p.dy, zEdge),
        ],
        _FaceKind.side,
        mat,
      ),
    );
    faces.add(
      _ModelFace(
        [
          _V3(p.dx, p.dy, zEdge),
          _V3(q.dx, q.dy, zEdge),
          _V3(tq.dx, tq.dy, zFront),
          _V3(tp.dx, tp.dy, zFront),
        ],
        _FaceKind.bevel,
        mat,
      ),
    );
  }
  faces.add(
    _ModelFace(
      [for (final p in top) _V3(p.dx, p.dy, zFront)],
      _FaceKind.front,
      mat,
    ),
  );
  faces.add(
    _ModelFace(
      [for (final p in outline.reversed) _V3(p.dx, p.dy, zBack)],
      _FaceKind.back,
      mat,
    ),
  );
  return faces;
}

List<_ModelFace> _ringFaces(
  List<Offset> outer,
  List<Offset> hole,
  double zBack,
  double zFront,
  double bevelInset,
  _Mat mat,
) {
  final faces = <_ModelFace>[];
  final n = outer.length;
  final chamfer = math.min((zFront - zBack) * 0.5, 0.035);
  final zEdge = zFront - chamfer;
  final outerTop = _scaleOutline(outer, 1 - bevelInset);

  for (var i = 0; i < n; i++) {
    final j = (i + 1) % n;
    final p = outer[i];
    final q = outer[j];
    final tp = outerTop[i];
    final tq = outerTop[j];
    final hi = hole[i];
    final hj = hole[j];

    faces.add(
      _ModelFace(
        [
          _V3(p.dx, p.dy, zBack),
          _V3(q.dx, q.dy, zBack),
          _V3(q.dx, q.dy, zEdge),
          _V3(p.dx, p.dy, zEdge),
        ],
        _FaceKind.side,
        mat,
      ),
    );
    faces.add(
      _ModelFace(
        [
          _V3(p.dx, p.dy, zEdge),
          _V3(q.dx, q.dy, zEdge),
          _V3(tq.dx, tq.dy, zFront),
          _V3(tp.dx, tp.dy, zFront),
        ],
        _FaceKind.bevel,
        mat,
      ),
    );
    faces.add(
      _ModelFace(
        [
          _V3(tp.dx, tp.dy, zFront),
          _V3(tq.dx, tq.dy, zFront),
          _V3(hj.dx, hj.dy, zFront),
          _V3(hi.dx, hi.dy, zFront),
        ],
        _FaceKind.front,
        mat,
      ),
    );
    faces.add(
      _ModelFace(
        [
          _V3(hi.dx, hi.dy, zBack),
          _V3(hi.dx, hi.dy, zFront),
          _V3(hj.dx, hj.dy, zFront),
          _V3(hj.dx, hj.dy, zBack),
        ],
        _FaceKind.inner,
        mat,
      ),
    );
  }
  return faces;
}

Color _litColor(Color base, double factor, double specular) {
  double channel(double c) {
    final v = c * 255.0 * factor + 255.0 * specular;
    return v.clamp(0.0, 255.0);
  }

  return Color.fromARGB(
    255,
    channel(base.r).round(),
    channel(base.g).round(),
    channel(base.b).round(),
  );
}

/// Procedural 3D interpretation of the Jidar mark: a rounded gold tile, a
/// beveled bezel, a shield frame, an inner shield field and a core crest.
/// All drawing is self-contained, depth-sorted and lit in view space.
class JidarLogo3DPainter extends CustomPainter {
  JidarLogo3DPainter({required this.progress, required this.palette});

  final double progress;
  final JidarLogoPalette palette;

  static final List<Offset> _tileOutline = _roundedRectOutline(0.98, 0.3);
  static final List<Offset> _shieldOutlinePoints = _shieldOutline();
  static final List<Offset> _tileBezelHole = _scaleOutline(_tileOutline, 0.86);
  static final List<Offset> _shieldFrameOuter = _scaleOutline(
    _shieldOutlinePoints,
    0.86,
  );
  static final List<Offset> _shieldFrameHole = _scaleOutline(
    _shieldOutlinePoints,
    0.62,
  );
  static final List<Offset> _shieldFieldOutline = _scaleOutline(
    _shieldOutlinePoints,
    0.606,
  );
  static final List<Offset> _crestOutline = _scaleOutline(
    _shieldOutlinePoints,
    0.3,
  );

  static final _V3 _lightDir = _normalize(const _V3(-0.42, 0.68, 0.6));
  static final _V3 _fillDir = _normalize(const _V3(0.55, -0.3, 0.55));
  static final _V3 _halfDir = _normalize(_lightDir + const _V3(0, 0, 1));

  static _V3 _normalize(_V3 v) {
    final len = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
    if (len == 0) return const _V3(0, 0, 1);
    return _V3(v.x / len, v.y / len, v.z / len);
  }

  static _V3 _newellNormal(List<_V3> points) {
    var nx = 0.0;
    var ny = 0.0;
    var nz = 0.0;
    final n = points.length;
    for (var i = 0; i < n; i++) {
      final cur = points[i];
      final next = points[(i + 1) % n];
      nx += (cur.y - next.y) * (cur.z + next.z);
      ny += (cur.z - next.z) * (cur.x + next.x);
      nz += (cur.x - next.x) * (cur.y + next.y);
    }
    return _normalize(_V3(nx, ny, nz));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = progress.clamp(0.0, 1.0).toDouble();
    final shortest = size.shortestSide;
    final center = Offset(size.width / 2, size.height / 2);

    final glowRect = Rect.fromCircle(center: center, radius: shortest * 0.5);
    canvas.drawCircle(
      center,
      shortest * 0.5,
      Paint()
        ..shader = RadialGradient(
          colors: [
            palette.glow.withValues(alpha: 0.2),
            palette.glow.withValues(alpha: 0.07),
            palette.glow.withValues(alpha: 0),
          ],
          stops: const [0, 0.58, 1],
        ).createShader(glowRect),
    );

    final shadowCenter = Offset(center.dx, center.dy + shortest * 0.34);
    final shadowRect = Rect.fromCenter(
      center: shadowCenter,
      width: shortest * (0.56 + 0.12 * p),
      height: shortest * 0.13,
    );
    canvas.drawOval(
      shadowRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            palette.shadow.withValues(alpha: 0.22 - 0.08 * p),
            palette.shadow.withValues(alpha: 0),
          ],
        ).createShader(shadowRect),
    );

    final tileMat = _Mat(
      palette.tileBase,
      palette.tileHighlight,
      palette.tileDeep,
      0.55,
    );
    final bezelMat = _Mat(
      palette.bezelBase,
      palette.bezelHighlight,
      palette.bezelDeep,
      0.9,
    );
    final frameMat = _Mat(
      palette.frameBase,
      palette.frameHighlight,
      palette.frameDeep,
      0.7,
    );
    final fieldMat = _Mat(
      palette.fieldBase,
      palette.fieldHighlight,
      palette.fieldDeep,
      0.45,
    );
    final crestMat = _Mat(
      palette.crestBase,
      palette.crestHighlight,
      palette.crestDeep,
      0.85,
    );

    final layers = <List<_ModelFace>>[
      _solidFaces(_tileOutline, -0.2, 0.04, 0.05, tileMat),
      _ringFaces(_tileOutline, _tileBezelHole, 0.04, 0.12, 0.03, bezelMat),
      _ringFaces(
        _shieldFrameOuter,
        _shieldFrameHole,
        0.1,
        0.22,
        0.035,
        frameMat,
      ),
      _solidFaces(_shieldFieldOutline, 0.06, 0.17, 0.04, fieldMat),
      _solidFaces(_crestOutline, 0.17, 0.28, 0.08, crestMat),
    ];
    final offsets = JidarLogo3DGeometry.offsetsFor(p);

    final yaw = 0.38 + 0.06 * p;
    final pitch = 0.23 + 0.09 * p;
    final cosYaw = math.cos(yaw);
    final sinYaw = math.sin(yaw);
    final cosPitch = math.cos(pitch);
    final sinPitch = math.sin(pitch);

    _V3 rotate(_V3 v) {
      final x1 = v.x * cosYaw + v.z * sinYaw;
      final z1 = -v.x * sinYaw + v.z * cosYaw;
      final y2 = v.y * cosPitch - z1 * sinPitch;
      final z2 = v.y * sinPitch + z1 * cosPitch;
      return _V3(x1, y2, z2);
    }

    const focal = 8.0;
    final scale = shortest / 3.05;
    Offset project(_V3 v) {
      final persp = focal / (focal - v.z);
      return Offset(
        center.dx + v.x * scale * persp,
        center.dy - v.y * scale * persp,
      );
    }

    final layerCenters = <Offset>[];
    for (final offset in offsets) {
      layerCenters.add(project(rotate(_V3(offset.dx, offset.dy, offset.dz))));
    }

    if (p > 0.01) {
      final guidePaint = Paint()
        ..color = palette.guide.withValues(alpha: 0.45 * p)
        ..strokeWidth = 0.9
        ..style = PaintingStyle.stroke;
      canvas.drawLine(layerCenters.first, layerCenters.last, guidePaint);
      final dotPaint = Paint()
        ..color = palette.guide.withValues(alpha: 0.5 * p);
      for (final c in layerCenters) {
        canvas.drawCircle(c, 1.4, dotPaint);
      }
    }

    final projected = <_ProjectedFace>[];
    for (var layer = 0; layer < layers.length; layer++) {
      final offset = offsets[layer];
      for (final face in layers[layer]) {
        final rotated = <_V3>[];
        var depth = 0.0;
        for (final v in face.points) {
          final r = rotate(
            _V3(v.x + offset.dx, v.y + offset.dy, v.z + offset.dz),
          );
          rotated.add(r);
          depth += r.z;
        }
        depth /= face.points.length;
        final normal = _newellNormal(rotated);
        if (normal.z <= 0.0001) continue;
        projected.add(
          _ProjectedFace(
            points: [for (final r in rotated) project(r)],
            depth: depth,
            normal: normal,
            kind: face.kind,
            mat: face.mat,
          ),
        );
      }
    }
    projected.sort((a, b) => a.depth.compareTo(b.depth));

    for (final face in projected) {
      final path = Path()..moveTo(face.points.first.dx, face.points.first.dy);
      for (var i = 1; i < face.points.length; i++) {
        path.lineTo(face.points[i].dx, face.points[i].dy);
      }
      path.close();

      final n = face.normal;
      final diffuse = math.max(0.0, n.dot(_lightDir));
      final fill = math.max(0.0, n.dot(_fillDir));
      final specBase = math.pow(math.max(0.0, n.dot(_halfDir)), 28).toDouble();
      final specular = specBase * face.mat.specular;
      final bounds = path.getBounds();

      if (face.kind == _FaceKind.front) {
        final top = _litColor(
          face.mat.highlight,
          0.84 + 0.24 * diffuse,
          specular * 0.4,
        );
        final mid = _litColor(
          face.mat.base,
          0.72 + 0.3 * diffuse,
          specular * 0.15,
        );
        final bottom = _litColor(face.mat.deep, 0.86 + 0.16 * fill, 0);
        final fillPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [top, mid, bottom],
            stops: const [0, 0.46, 1],
          ).createShader(bounds);
        canvas.drawPath(path, fillPaint);

        final sheen = 0.05 + 0.18 * specular;
        if (sheen > 0.04) {
          final sheenPaint = Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.center,
              colors: [
                jidarWhite.withValues(alpha: sheen),
                jidarWhite.withValues(alpha: 0),
              ],
            ).createShader(bounds);
          canvas.drawPath(path, sheenPaint);
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.7
            ..color = face.mat.highlight.withValues(alpha: 0.28),
        );
      } else {
        final Color base;
        final double factor;
        switch (face.kind) {
          case _FaceKind.bevel:
            base = Color.lerp(face.mat.highlight, face.mat.base, 0.36)!;
            factor = 0.66 + 0.58 * diffuse + 0.16 * fill;
          case _FaceKind.side:
            base = face.mat.deep;
            factor = 0.78 + 0.62 * diffuse + 0.18 * fill;
          case _FaceKind.inner:
            base = Color.lerp(face.mat.deep, face.mat.base, 0.28)!;
            factor = 0.5 + 0.5 * diffuse;
          case _FaceKind.back:
            base = face.mat.deep;
            factor = 0.5;
          case _FaceKind.front:
            base = face.mat.base;
            factor = 1.0;
        }
        final color = _litColor(
          base,
          factor,
          face.kind == _FaceKind.bevel ? specular * 0.45 : 0,
        );
        final paint = Paint()..color = color;
        canvas.drawPath(path, paint);
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.7
            ..color = color,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant JidarLogo3DPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.palette != palette;
  }
}

/// Interactive, scrubbable exploded view of the procedural 3D Jidar mark.
/// Progress is driven only by the user—there is no idle or looping animation.
class JidarExplodedLogoView extends StatefulWidget {
  const JidarExplodedLogoView({
    super.key,
    required this.logoSize,
    this.compact = false,
    this.initialProgress = 0,
    this.onProgressChanged,
  });

  final double logoSize;
  final bool compact;
  final double initialProgress;
  final ValueChanged<double>? onProgressChanged;

  @override
  State<JidarExplodedLogoView> createState() => _JidarExplodedLogoViewState();
}

class _JidarExplodedLogoViewState extends State<JidarExplodedLogoView> {
  late double _progress = widget.initialProgress.clamp(0.0, 1.0).toDouble();

  void _setProgress(double next) {
    final clamped = next.clamp(0.0, 1.0).toDouble();
    if ((clamped - _progress).abs() < 0.0005) return;
    setState(() => _progress = clamped);
    widget.onProgressChanged?.call(_progress);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = JidarTokens.of(context);
    final palette = JidarLogoPalette.fromTheme(
      tokens,
      scheme,
      theme.brightness,
    );
    final compact = widget.compact;
    final logoSize = widget.logoSize;
    final dragWidth = math.max(logoSize * 0.9, 120.0);

    final percentStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: compact ? 10 : 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.4,
      color: scheme.primary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.resizeLeftRight,
          child: GestureDetector(
            key: const Key('lockscreen-logo-drag'),
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: (details) {
              _setProgress(_progress + (details.primaryDelta ?? 0) / dragWidth);
            },
            child: SizedBox(
              width: logoSize,
              height: logoSize,
              child: RepaintBoundary(
                child: CustomPaint(
                  key: const Key('lockscreen-logo-3d'),
                  painter: JidarLogo3DPainter(
                    progress: _progress,
                    palette: palette,
                  ),
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: compact ? 2 : 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    'EXPLODED VIEW',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: compact ? 9.5 : 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: compact ? 1.6 : 2.1,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${(_progress * 100).round()}%',
                  key: const Key('lockscreen-explode-percent'),
                  style: percentStyle,
                ),
              ],
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2,
              activeTrackColor: scheme.primary,
              inactiveTrackColor: scheme.outlineVariant.withValues(alpha: 0.7),
              thumbColor: scheme.primary,
              overlayColor: scheme.primary.withValues(alpha: 0.14),
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: compact ? 6 : 7,
              ),
              overlayShape: RoundSliderOverlayShape(
                overlayRadius: compact ? 14 : 17,
              ),
              tickMarkShape: SliderTickMarkShape.noTickMark,
            ),
            child: Slider(
              key: const Key('lockscreen-explode-slider'),
              value: _progress,
              onChanged: _setProgress,
              semanticFormatterCallback: (value) =>
                  'Exploded view ${(value * 100).round()} percent',
            ),
          ),
        ),
        if (!compact)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'ASSEMBLED',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.3,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    'FIVE LAYERS',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.3,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
