// Fictional artwork shared by browser-free Flutter widget tests and the
// actual iOS simulator preview. No network or real music assets.
import 'dart:typed_data';
import 'dart:ui';

Future<Uint8List> demoCover(int i) async {
  const size = 512.0;
  const palettes = [
    [Color(0xff183c4d), Color(0xffd78e4d)],
    [Color(0xff462d63), Color(0xffd17c98)],
    [Color(0xff184b40), Color(0xffc7ba76)],
  ];
  final colors = palettes[i % palettes.length];
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), Paint()..shader =
    Gradient.linear(Offset.zero, const Offset(size, size), colors));
  canvas.drawCircle(const Offset(330, 170), 110, Paint()..color =
    const Color(0xffffffff).withValues(alpha: .36));
  for (int n = 0; n < 7; n++) {
    final path = Path()
      ..moveTo(0, 315.0 + n * 25)
      ..quadraticBezierTo(250, 155.0 + n * 35, size, 355.0 + n * 25)
      ..lineTo(size, size)..lineTo(0, size)..close();
    canvas.drawPath(path, Paint()..color = colors.first.withValues(alpha: .20));
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(512, 512);
  final data = (await image.toByteData(format: ImageByteFormat.png))!;
  image.dispose();
  picture.dispose();
  return data.buffer.asUint8List();
}

