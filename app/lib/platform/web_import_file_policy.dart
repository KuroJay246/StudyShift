enum WebImportFileKind {
  calendar,
  table,
  nativeRecognitionUnavailable,
  unsupported,
}

/// Lists formats that the local browser preview can or cannot read safely.
/// Native PDF/OCR handling stays on Android; the browser never uploads files.
abstract final class WebImportFilePolicy {
  static WebImportFileKind classify(String fileName) {
    final extension = fileName.trim().split('.').last.toLowerCase();
    if (extension == fileName.trim().toLowerCase()) {
      return WebImportFileKind.unsupported;
    }
    return switch (extension) {
      'ics' => WebImportFileKind.calendar,
      'csv' || 'xlsx' => WebImportFileKind.table,
      'pdf' || 'png' || 'jpg' || 'jpeg' || 'webp' || 'heic' =>
        WebImportFileKind.nativeRecognitionUnavailable,
      _ => WebImportFileKind.unsupported,
    };
  }

  static String errorMessage(String fileName) => switch (classify(fileName)) {
    WebImportFileKind.nativeRecognitionUnavailable =>
      'PDF and image recognition is not available in the browser preview. Choose a CSV, XLSX or ICS file instead.',
    WebImportFileKind.unsupported =>
      'This file type is not supported in the browser preview. Choose a CSV, XLSX or ICS file.',
    WebImportFileKind.calendar || WebImportFileKind.table =>
      'This file type can be read in the browser preview.',
  };
}
