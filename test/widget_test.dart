import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:folio_reader/main.dart';
import 'package:folio_reader/models/book.dart';
import 'package:folio_reader/screens/home_screen.dart';
import 'package:folio_reader/screens/library_screen.dart';
import 'package:folio_reader/services/epub_service.dart';
import 'package:folio_reader/services/import_service.dart';
import 'package:folio_reader/services/preferences_service.dart';
import 'package:folio_reader/widgets/page_curl_view.dart';

void main() {
  test('Book progress calculations and format category mapping', () {
    expect(BookFormatX.fromExtension('.cbz')?.category, BookCategory.comic);
    expect(BookFormatX.fromExtension('epub')?.category, BookCategory.book);
    expect(BookFormatX.fromExtension('m4b')?.category, BookCategory.audiobook);

    final book = Book(
      id: '1',
      title: 'Teste',
      author: 'Autor',
      category: BookCategory.book,
      format: BookFormat.epub,
      localPath: '/tmp/teste.epub',
      totalPages: 10,
      currentPage: 4,
      addedAt: DateTime(2026),
      lastReadAt: DateTime(2026),
    );
    expect(book.progressPercent, 50);
    expect(book.statusLabel, 'Pág. 5');
  });

  test('EPUB paginator splits long text into viewport-fitting pages', () {
    final chapters = [
      EpubChapter(
        title: 'Capítulo 1',
        text: List.generate(
          30,
          (i) => 'Parágrafo $i com conteúdo suficiente para testar paginação no leitor.',
        ).join('\n\n'),
      ),
    ];
    final pages = EpubService.instance.paginateChapters(
      chapters: chapters,
      viewportSize: const Size(360, 640),
      textStyle: const TextStyle(fontSize: 18, height: 1.5),
    );
    expect(pages.length, greaterThan(1));
    expect(pages.first.chapterTitle, 'Capítulo 1');
  });

  testWidgets('FolioReaderApp renders 4 navigation tabs', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await PreferencesService.instance.init();

    await tester.pumpWidget(const FolioReaderApp());
    await tester.pump();

    expect(find.text('Início'), findsWidgets);
    expect(find.text('Biblioteca'), findsOneWidget);
    expect(find.text('Buscar'), findsOneWidget);
    expect(find.text('Você'), findsOneWidget);
  });

  testWidgets('PageCurlView navigates on right edge tap', (tester) async {
    var current = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => PageCurlView(
              pageCount: 3,
              currentPage: current,
              style: PageTurnStyle.curl,
              onPageChanged: (next) => setState(() => current = next),
              pageBuilder: (_, idx) => Center(child: Text('Página $idx')),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Página 0'), findsOneWidget);
    await tester.tapAt(const Offset(750, 300));
    await tester.pumpAndSettle();
    expect(current, 1);
    expect(find.text('Página 1'), findsOneWidget);
  });

  testWidgets('PageCurlView advances on bottom-left tap (left-hand forward)',
      (tester) async {
    var current = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => PageCurlView(
              pageCount: 3,
              currentPage: current,
              style: PageTurnStyle.curl,
              onPageChanged: (next) => setState(() => current = next),
              pageBuilder: (_, idx) => Center(child: Text('Página $idx')),
            ),
          ),
        ),
      ),
    );

    await tester.tapAt(const Offset(60, 480));
    await tester.pumpAndSettle();
    expect(current, 1);
  });

  test('ImportService infers series name for stacked volumes', () {
    expect(
      ImportService.inferSeriesName('Wilder Needs Vol. 02'),
      'Wilder Needs',
    );
    expect(
      ImportService.inferSeriesName('Duna 1'),
      'Duna',
    );
  });

  testWidgets('FolioReaderApp handles portrait to landscape resize cleanly',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await PreferencesService.instance.init();

    tester.view.physicalSize = const Size(800, 1280);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const FolioReaderApp());
    await tester.pump();
    expect(find.text('Início'), findsWidgets);

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    expect(find.text('Início'), findsWidgets);

    tester.view.physicalSize = const Size(800, 1280);
    await tester.pumpAndSettle();
    expect(find.text('Início'), findsWidgets);
  });

  testWidgets('HomeScreen hides +18 books and Library separates finished items',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await PreferencesService.instance.init();

    final normalBook = Book(
      id: 'b1',
      title: 'Livro Padrão',
      author: 'Autor',
      category: BookCategory.book,
      format: BookFormat.epub,
      localPath: '/tmp/b1.epub',
      addedAt: DateTime(2026),
    );
    final finishedBook = Book(
      id: 'b2',
      title: 'Livro Concluído',
      author: 'Autor',
      category: BookCategory.book,
      format: BookFormat.epub,
      localPath: '/tmp/b2.epub',
      isFinished: true,
      addedAt: DateTime(2026),
    );
    final adultComic = Book(
      id: 'c1',
      title: 'HQ Secreta',
      author: 'Autor',
      category: BookCategory.comic,
      format: BookFormat.cbz,
      localPath: '/tmp/c1.cbz',
      isAdult: true,
      addedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeScreen(
            books: [adultComic, normalBook],
            readingLogs: const {},
            onOpenBook: (_) {},
            onOpenImport: () {},
            onOpenSmb: () {},
          ),
        ),
      ),
    );
    expect(find.text('Livro Padrão'), findsWidgets);
    expect(find.text('HQ Secreta'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryScreen(
            books: [normalBook, finishedBook],
            onOpenBook: (_) {},
            onImportLocal: () {},
            onOpenSmb: () {},
            onLibraryChanged: () {},
          ),
        ),
      ),
    );
    expect(find.text('Lidos (1)'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsWidgets);
  });
}
