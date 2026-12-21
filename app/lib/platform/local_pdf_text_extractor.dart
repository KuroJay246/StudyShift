// Exposes local PDF text-layer extraction on native targets while giving the
// browser preview an explicit unsupported result. Browser builds must not
// pull in PDFium's `dart:ffi` implementation.
export 'pdf_recognized_text_merge.dart';
export 'local_pdf_text_extractor_unsupported.dart'
    if (dart.library.io) 'local_pdf_text_extractor_io.dart';
