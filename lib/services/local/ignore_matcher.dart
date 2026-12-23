/// Matches normalized POSIX relative paths against glob-like ignore patterns.
///
/// Examples:
/// - `.DS_Store` matches `.DS_Store` or `nested/.DS_Store`
/// - `*.tmp` matches `foo.tmp` or `sub/bar.tmp`
/// - `.git` matches `.git` and everything under `.git/...`
/// - `build/output/*` matches paths starting with `build/output/`
class IgnoreMatcher {
  IgnoreMatcher(List<String> patterns)
      : _matchers = patterns
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty)
            .map(_compilePattern)
            .toList(growable: false);

  final List<_CompiledPattern> _matchers;

  /// Always ignore DriveSync atomic temporary files.
  static const String tempPrefix = '.drivesync_tmp_';

  bool shouldIgnore(String relativePath) {
    if (relativePath.isEmpty) return false;
    final segments = relativePath.split('/');
    for (final segment in segments) {
      if (segment.startsWith(tempPrefix)) return true;
    }

    for (final matcher in _matchers) {
      if (matcher.matchesPath(relativePath, segments)) {
        return true;
      }
    }
    return false;
  }

  static _CompiledPattern _compilePattern(String pattern) {
    final normalized = pattern.replaceAll(r'\', '/');
    final isPathPattern = normalized.contains('/');
    final regexStr = _globToRegex(normalized);
    return _CompiledPattern(
      regex: RegExp('^$regexStr\$', caseSensitive: false),
      isPathPattern: isPathPattern,
    );
  }

  static String _globToRegex(String glob) {
    final buffer = StringBuffer();
    for (var i = 0; i < glob.length; i++) {
      final ch = glob[i];
      switch (ch) {
        case '*':
          if (i + 1 < glob.length && glob[i + 1] == '*') {
            buffer.write('.*');
            i++;
          } else {
            buffer.write('[^/]*');
          }
        case '?':
          buffer.write('[^/]');
        case '.':
        case '+':
        case '^':
        case r'$':
        case '(':
        case ')':
        case '[':
        case ']':
        case '{':
        case '}':
        case '|':
        case r'\':
          buffer.write('\\$ch');
        default:
          buffer.write(ch);
      }
    }
    return buffer.toString();
  }
}

class _CompiledPattern {
  const _CompiledPattern({
    required this.regex,
    required this.isPathPattern,
  });

  final RegExp regex;
  final bool isPathPattern;

  bool matchesPath(String relativePath, List<String> segments) {
    if (isPathPattern) {
      return regex.hasMatch(relativePath);
    }
    // Segment-level match: if any path segment matches (e.g. `.git` or `Thumbs.db`),
    // ignore the item and its descendants.
    for (final segment in segments) {
      if (regex.hasMatch(segment)) return true;
    }
    return false;
  }
}
