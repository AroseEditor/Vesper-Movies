import 'package:flutter/widgets.dart';

/// Subset of barcode formats used by QR pairing dialogs.
enum BarcodeFormat {
  all,
  qrCode,
}

/// Error codes exposed by [MobileScannerException].
enum MobileScannerErrorCode {
  unsupported,
  permissionDenied,
  genericError,
}

/// Decoded barcode payload stub.
class Barcode {
  final String? rawValue;

  const Barcode({this.rawValue});
}

/// Frame capture payload stub.
class BarcodeCapture {
  final List<Barcode> barcodes;

  const BarcodeCapture({this.barcodes = const []});
}

/// Exception type passed to [MobileScanner.errorBuilder].
class MobileScannerException implements Exception {
  final MobileScannerErrorCode errorCode;
  final Object? errorDetails;

  const MobileScannerException({
    required this.errorCode,
    this.errorDetails,
  });
}

/// No-op scanner controller for platforms without camera capture support.
class MobileScannerController {
  final List<BarcodeFormat> formats;

  MobileScannerController({this.formats = const []});

  Future<void> toggleTorch() async {}

  void dispose() {}
}

/// No-op scanner widget that invokes [errorBuilder] with [MobileScannerErrorCode.unsupported].
class MobileScanner extends StatelessWidget {
  final MobileScannerController? controller;
  final void Function(BarcodeCapture capture)? onDetect;
  final Widget Function(BuildContext context, MobileScannerException error)?
      errorBuilder;

  const MobileScanner({
    super.key,
    this.controller,
    this.onDetect,
    this.errorBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final builder = errorBuilder;
    if (builder != null) {
      return builder(
        context,
        const MobileScannerException(
          errorCode: MobileScannerErrorCode.unsupported,
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
