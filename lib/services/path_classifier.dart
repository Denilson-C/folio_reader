/// Classificação automática (+18 / série) a partir das pastas do arquivo.
///
/// Dart puro, sem imports do Flutter, para poder ser testado isoladamente.
///
/// Regras:
/// - Se qualquer pasta do caminho for um marcador adulto (`+18`, `18+`,
///   `adulto(s)`, `adult`, `nsfw`, `xxx` — sem diferenciar maiúsculas e
///   tolerando espaços/colchetes ao redor), o item é marcado como adulto.
/// - O nome da série é a pasta "significativa" mais próxima do arquivo,
///   pulando pastas genéricas (`HQs`, `Livros`, `+18`, `HQs Furry`,
///   `Downloads`, `storage`, `emulated`, `0`, ...). Se não houver pasta
///   significativa, [PathClassification.seriesName] é `null` e quem chama
///   pode cair para a inferência pelo título.
/// - Com [rootPath] (pasta vigiada), só as pastas abaixo da raiz contam
///   para a série; o nome da própria raiz ainda conta para a detecção de
///   adulto (vigiar a pasta `+18` marca tudo dentro dela como adulto),
///   mas a raiz não vira nome de série.
class PathClassification {
  final bool isAdult;
  final String? seriesName;

  const PathClassification({required this.isAdult, this.seriesName});

  @override
  String toString() =>
      'PathClassification(isAdult: $isAdult, seriesName: $seriesName)';
}

/// Marcadores de pasta adulta, já normalizados (minúsculas, sem colchetes).
const Set<String> _adultMarkers = {
  '+18',
  '18+',
  'adulto',
  'adultos',
  'adult',
  'nsfw',
  'xxx',
  'r18',
  'r-18',
};

/// Pastas genéricas que nunca viram nome de série (normalizadas).
const Set<String> _genericFolders = {
  // Marcadores adultos e coleções do usuário.
  '+18',
  '18+',
  'adulto',
  'adultos',
  'adult',
  'nsfw',
  'xxx',
  'r18',
  'r-18',
  'hqs furry',
  'traduzidas',
  'traduzidos',
  // Categorias comuns de biblioteca.
  'hq',
  'hqs',
  'comics',
  'comic',
  'mangas',
  'mangás',
  'manga',
  'mangá',
  'livros',
  'livro',
  'e-livros',
  'ebooks',
  'e-books',
  'books',
  'book',
  'biblioteca',
  'library',
  'media',
  'midia',
  'mídia',
  // Pastas de sistema / armazenamento (Android, NAS, desktop).
  'hd',
  'storage',
  'emulated',
  '0',
  'android',
  'data',
  'downloads',
  'download',
  'documents',
  'documentos',
  'documento',
  'dcim',
  'pictures',
  'home',
  'users',
  'user',
  'mnt',
  'var',
  'tmp',
  'temp',
  'smb',
  'nas',
  'share',
  'shared',
  'public',
  'volumes',
  'volume1',
  'volume2',
};

/// Normaliza um segmento para comparação: minúsculas, sem espaços nas
/// pontas e sem colchetes/parênteses ao redor (ex.: `[+18]` -> `+18`).
String _normalizeSegment(String segment) {
  var s = segment.trim().toLowerCase();
  // Remove colchetes/parênteses/chaves que envolvem o segmento inteiro.
  while (s.length >= 2 &&
      ((s.startsWith('[') && s.endsWith(']')) ||
          (s.startsWith('(') && s.endsWith(')')) ||
          (s.startsWith('{') && s.endsWith('}')))) {
    s = s.substring(1, s.length - 1).trim();
  }
  return s;
}

/// Quebra um caminho em segmentos, aceitando `/` e `\` (SMB/Windows),
/// ignorando segmentos vazios e `.` (mas mantendo `..` fora da conta,
/// pois ele não nomeia pasta nenhuma).
List<String> _segmentsOf(String path) {
  return path
      .split(RegExp(r'[/\\]'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty && s != '.' && s != '..')
      .toList();
}

/// Classifica [filePath] pelas pastas dele.
///
/// [rootPath] opcional: pasta vigiada de onde o arquivo veio. Pastas acima
/// da raiz são ignoradas; o nome da raiz conta só para a detecção de
/// adulto, não como série. Se [filePath] não estiver abaixo de [rootPath],
/// a raiz é ignorada e o caminho inteiro é usado.
PathClassification classifyPath(String filePath, {String? rootPath}) {
  final segments = _segmentsOf(filePath);
  if (segments.isEmpty) {
    return const PathClassification(isAdult: false);
  }
  // O último segmento é o nome do arquivo; só pastas classificam.
  final folders = segments.sublist(0, segments.length - 1);

  var adultFolders = folders;
  var seriesFolders = folders;

  if (rootPath != null && rootPath.trim().isNotEmpty) {
    final rootSegments = _segmentsOf(rootPath);
    if (rootSegments.isNotEmpty && _isPrefix(rootSegments, folders)) {
      // Adulto: nome da raiz + pastas abaixo dela.
      adultFolders = folders.sublist(rootSegments.length - 1);
      // Série: só pastas estritamente abaixo da raiz.
      seriesFolders = folders.sublist(rootSegments.length);
    }
  }

  final isAdult = adultFolders.any(
    (f) => _adultMarkers.contains(_normalizeSegment(f)),
  );

  String? seriesName;
  for (final folder in seriesFolders.reversed) {
    if (!_genericFolders.contains(_normalizeSegment(folder))) {
      seriesName = folder.trim();
      break;
    }
  }

  return PathClassification(isAdult: isAdult, seriesName: seriesName);
}

bool _isPrefix(List<String> prefix, List<String> path) {
  if (prefix.length > path.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (_normalizeSegment(prefix[i]) != _normalizeSegment(path[i])) {
      return false;
    }
  }
  return true;
}
