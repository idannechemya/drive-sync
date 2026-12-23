/// Normalized representation of a local or Google Drive file or folder.
///
/// All [relativePath] values use POSIX forward slashes (`a/b/c.txt`) with no
/// leading or trailing slash so Android and Windows compare paths identically.
class FileEntry {
  const FileEntry({
    required this.relativePath,
    required this.isDirectory,
    this.size = 0,
    this.md5,
    this.modifiedTime,
    this.driveId,
    this.parentDriveId,
    this.mimeType,
  });

  final String relativePath;
  final bool isDirectory;
  final int size;
  final String? md5;
  final DateTime? modifiedTime;
  final String? driveId;
  final String? parentDriveId;
  final String? mimeType;

  String get name {
    final idx = relativePath.lastIndexOf('/');
    return idx == -1 ? relativePath : relativePath.substring(idx + 1);
  }

  String get parentPath {
    final idx = relativePath.lastIndexOf('/');
    return idx == -1 ? '' : relativePath.substring(0, idx);
  }

  int get depth => relativePath.isEmpty ? 0 : relativePath.split('/').length;

  /// Returns true when two file entries have matching content.
  bool contentEquals(FileEntry other) {
    if (isDirectory != other.isDirectory) return false;
    if (isDirectory) return true;
    if (size != other.size) return false;
    if (md5 != null && other.md5 != null) {
      return md5!.toLowerCase() == other.md5!.toLowerCase();
    }
    return false;
  }

  @override
  String toString() =>
      'FileEntry($relativePath, dir=$isDirectory, size=$size, md5=$md5)';
}

/// Summary of a folder inside Google Drive used by the folder picker.
class DriveFolderItem {
  const DriveFolderItem({
    required this.id,
    required this.name,
    this.modifiedTime,
  });

  final String id;
  final String name;
  final DateTime? modifiedTime;
}
