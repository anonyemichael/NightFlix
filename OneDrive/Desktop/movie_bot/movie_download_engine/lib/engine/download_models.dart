import 'dart:io';

enum DownloadStatus {
  idle,
  probing,
  downloading,
  paused,
  retrying,
  completed,
  failed,
}

class DownloadProgress {
  final int downloadedBytes;
  final int totalBytes;
  final double speedBytesPerSec;
  final double percentage;
  final Duration? eta;
  final DownloadStatus status;
  final String? errorMessage;

  const DownloadProgress({
    required this.downloadedBytes,
    required this.totalBytes,
    required this.speedBytesPerSec,
    required this.percentage,
    required this.status,
    this.eta,
    this.errorMessage,
  });

  String get humanSpeed {
    if (speedBytesPerSec < 1024) {
      return '${speedBytesPerSec.toStringAsFixed(1)} B/s';
    } else if (speedBytesPerSec < 1024 * 1024) {
      return '${(speedBytesPerSec / 1024).toStringAsFixed(1)} KB/s';
    } else {
      return '${(speedBytesPerSec / (1024 * 1024)).toStringAsFixed(2)} MB/s';
    }
  }

  String get humanDownloaded {
    return _formatBytes(downloadedBytes);
  }

  String get humanTotal {
    return _formatBytes(totalBytes);
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

class PartRange {
  final int partIndex;
  final int startOffset;
  int endOffset;
  int downloaded;

  PartRange({
    required this.partIndex,
    required this.startOffset,
    required this.endOffset,
    this.downloaded = 0,
  });

  int get length => endOffset - startOffset + 1;
  int get currentOffset => startOffset + downloaded;
  int get remaining => length - downloaded;
  bool get isComplete => downloaded >= length;

  /// Splits remaining un-downloaded bytes with an idle worker (Work-Stealing)
  PartRange? stealWork({int minBytesToSplit = 1024 * 1024}) {
    final rem = remaining;
    if (rem < minBytesToSplit) return null;

    final half = rem ~/ 2;
    final splitOffset = currentOffset + half;
    final originalEnd = endOffset;
    endOffset = splitOffset - 1;

    return PartRange(
      partIndex: -1,
      startOffset: splitOffset,
      endOffset: originalEnd,
    );
  }

  Map<String, dynamic> toJson() => {
        'partIndex': partIndex,
        'startOffset': startOffset,
        'endOffset': endOffset,
        'downloaded': downloaded,
      };

  factory PartRange.fromJson(Map<String, dynamic> json) => PartRange(
        partIndex: json['partIndex'] as int,
        startOffset: json['startOffset'] as int,
        endOffset: json['endOffset'] as int,
        downloaded: json['downloaded'] as int? ?? 0,
      );
}

class DownloadJob {
  final String id;
  final String title;
  final String url;
  final Map<String, dynamic> headers;
  final File targetFile;
  final int numberOfConnections;
  int totalBytes;
  DownloadStatus status;

  DownloadJob({
    required this.id,
    required this.title,
    required this.url,
    required this.targetFile,
    this.headers = const {},
    this.numberOfConnections = 8,
    this.totalBytes = 0,
    this.status = DownloadStatus.idle,
  });

  File get partialFile => File('${targetFile.path}.download-part');
  File get checkpointFile => File('${targetFile.path}.checkpoint.json');
}
