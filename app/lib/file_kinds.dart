import 'models.dart';

/// Type-derived views over the shared file storage. Files remain one row in the
/// vault; Documents, Photos and Videos simply filter that storage by file type.
enum VaultFileKind { document, photo, video, other }

const Set<String> photoExtensions = {
  'jpg',
  'jpeg',
  'png',
  'heic',
  'heif',
  'webp',
  'gif',
  'bmp',
  'tif',
  'tiff',
  'avif',
};

const Set<String> videoExtensions = {
  'mp4',
  'mov',
  'mkv',
  'webm',
  'avi',
  'm4v',
  'mpg',
  'mpeg',
  'wmv',
  '3gp',
  'flv',
  'ogv',
};

const Set<String> documentExtensions = {
  'pdf',
  'doc',
  'docx',
  'xls',
  'xlsx',
  'ppt',
  'pptx',
  'odt',
  'ods',
  'odp',
  'txt',
  'md',
  'markdown',
  'rtf',
  'csv',
  'json',
  'yaml',
  'yml',
  'log',
  'xml',
  'html',
  'htm',
  'epub',
};

String fileExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

VaultFileKind fileKindFor(String name, String mimeType) {
  final ext = fileExtension(name);
  final mime = mimeType.toLowerCase();
  if (photoExtensions.contains(ext) || mime.startsWith('image/')) {
    return VaultFileKind.photo;
  }
  if (videoExtensions.contains(ext) || mime.startsWith('video/')) {
    return VaultFileKind.video;
  }
  if (documentExtensions.contains(ext) ||
      mime == 'application/pdf' ||
      mime.startsWith('text/') ||
      mime.contains('wordprocessingml') ||
      mime.contains('spreadsheetml') ||
      mime.contains('presentationml') ||
      mime.contains('opendocument') ||
      mime == 'application/msword' ||
      mime == 'application/rtf') {
    return VaultFileKind.document;
  }
  return VaultFileKind.other;
}

VaultFileKind vaultFileKind(VaultFile file) => fileKindFor(file.name, file.mimeType);

bool isDocumentFile(VaultFile file) => vaultFileKind(file) == VaultFileKind.document;
bool isPhotoFile(VaultFile file) => vaultFileKind(file) == VaultFileKind.photo;
bool isVideoFile(VaultFile file) => vaultFileKind(file) == VaultFileKind.video;
