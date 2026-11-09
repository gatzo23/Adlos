import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:zxing_lib/zxing.dart';
import 'package:zxing_lib/common.dart';
import '../../../core/l10n/app_localizations.dart';

// --- QR SCANNER ---
class ScannerOverlayPainter extends CustomPainter {
  final Rect scanArea;
  final double borderRadius;
  final double borderWidth;
  final Color borderColor;

  ScannerOverlayPainter({
    required this.scanArea,
    this.borderRadius = 12.0,
    this.borderWidth = 4.0,
    this.borderColor = Colors.yellowAccent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black.withOpacity(0.6)
      ..style = PaintingStyle.fill;

    // Draw background outside scan area
    final backgroundPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRRect(RRect.fromRectAndRadius(scanArea, Radius.circular(borderRadius)))
      ..fillType = PathFillType.evenOdd;
    
    canvas.drawPath(backgroundPath, paint);

    // Draw borders of scan area
    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = borderWidth;

    final rrect = RRect.fromRectAndRadius(scanArea, Radius.circular(borderRadius));
    canvas.drawRRect(rrect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class QRScannerScreen extends StatefulWidget {
  final Function(String) onScanSuccess;
  final VoidCallback? onManualAdd;

  const QRScannerScreen({
    super.key,
    required this.onScanSuccess,
    this.onManualAdd,
  });

  @override
  State<QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<QRScannerScreen> {
  final MobileScannerController controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  bool _hasScanned = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_hasScanned) return;
    final List<Barcode> barcodes = capture.barcodes;
    for (final barcode in barcodes) {
      final String scannedValue = barcode.rawValue ?? '';
      if (scannedValue.isNotEmpty) {
        setState(() {
          _hasScanned = true;
        });
        debugPrint('Scanned QR code via camera: $scannedValue');
        Navigator.pop(context);
        widget.onScanSuccess(scannedValue);
        break;
      }
    }
  }

  void _scanFromGallery() async {
    final ImagePicker picker = ImagePicker();
    final XFile? pickedFile = await picker.pickImage(source: ImageSource.gallery);
    if (pickedFile == null) return;
    
    try {
      final BarcodeCapture? capture = await controller.analyzeImage(pickedFile.path);
      if (capture != null && capture.barcodes.isNotEmpty) {
        final code = capture.barcodes.first.rawValue ?? '';
        if (code.isNotEmpty && !_hasScanned) {
          setState(() {
            _hasScanned = true;
          });
          debugPrint('Scanned QR code from gallery via analyzeImage: $code');
          if (mounted) Navigator.pop(context);
          widget.onScanSuccess(code);
          return;
        }
      }
      throw Exception("Code nicht im Bild gefunden");
    } catch (e1) {
      debugPrint("analyzeImage error: $e1");
      try {
        final Uint8List bytes = await pickedFile.readAsBytes();
        final img.Image? decodedImage = img.decodeImage(bytes);
        if (decodedImage == null) throw Exception("Bild fehlerhaft.");
        final RGBLuminanceSource luminanceSource = RGBLuminanceSource(
          decodedImage.width,
          decodedImage.height,
          decodedImage.getBytes(order: img.ChannelOrder.rgba).buffer.asInt32List(),
        );
        final BinaryBitmap bitmap = BinaryBitmap(HybridBinarizer(luminanceSource));
        final MultiFormatReader reader = MultiFormatReader();
        final Result result = reader.decode(bitmap);
        final String scannedId = result.text;
        if (scannedId.isNotEmpty && !_hasScanned) {
          setState(() {
            _hasScanned = true;
          });
          debugPrint('Scanned QR code from gallery via ZXing: $scannedId');
          if (mounted) Navigator.pop(context);
          widget.onScanSuccess(scannedId);
        } else {
          throw Exception("Code leer.");
        }
      } catch (e2) {
        debugPrint("ZXing error: $e2");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr(
                'QR-Code nicht erkannt. Bitte nah, flach und scharf abfotografieren!',
                'QR code not recognized. Please take a close, flat, and sharp photo!',
              )),
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final scanAreaSize = size.width * 0.65;
    final scanArea = Rect.fromLTWH(
      (size.width - scanAreaSize) / 2,
      (size.height - scanAreaSize) / 2 - 40,
      scanAreaSize,
      scanAreaSize,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Einladung scannen', 'Scan invitation')),
        actions: [
          IconButton(
            icon: const Icon(Icons.flash_on, color: Colors.white70),
            onPressed: () => controller.toggleTorch(),
          ),
          IconButton(
            icon: const Icon(Icons.switch_camera, color: Colors.white70),
            onPressed: () => controller.switchCamera(),
          ),
          if (widget.onManualAdd != null)
            IconButton(
              icon: const Icon(Icons.keyboard, color: Colors.white),
              onPressed: () {
                Navigator.pop(context);
                widget.onManualAdd!();
              },
            ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: controller,
            onDetect: _onDetect,
          ),
          Positioned.fill(
            child: CustomPaint(
              painter: ScannerOverlayPainter(scanArea: scanArea),
            ),
          ),
          Positioned(
            bottom: 40,
            left: 20,
            right: 20,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr('QR-Code im Kasten positionieren', 'Position QR code inside the frame'),
                  style: const TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w500),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  icon: const Icon(Icons.photo_library),
                  label: Text(tr('QR-Code aus Galerie wählen', 'Choose QR code from gallery')),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
                    backgroundColor: Colors.deepPurpleAccent,
                  ),
                  onPressed: _scanFromGallery,
                ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('Abbrechen', 'Cancel'), style: const TextStyle(color: Colors.grey, fontSize: 16)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
