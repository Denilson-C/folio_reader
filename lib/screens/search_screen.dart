import 'package:material_ui/material_ui.dart';

import '../models/book.dart';
import '../services/database_service.dart';
import '../widgets/book_cover_widget.dart';

/// Search tab ("Buscar"): unified search across books, authors, and highlights ("Grifos recentes").
class SearchScreen extends StatefulWidget {
  final List<Book> books;
  final List<HighlightNote> highlights;
  final ValueChanged<Book> onOpenBook;
  final VoidCallback onRefresh;

  const SearchScreen({
    super.key,
    required this.books,
    required this.highlights,
    required this.onOpenBook,
    required this.onRefresh,
  });

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final matchedBooks = q.isEmpty
        ? <Book>[]
        : widget.books
            .where((b) =>
                b.title.toLowerCase().contains(q) ||
                b.author.toLowerCase().contains(q))
            .toList();

    final matchedHighlights = q.isEmpty
        ? widget.highlights
        : widget.highlights
            .where((h) =>
                h.excerpt.toLowerCase().contains(q) ||
                h.note.toLowerCase().contains(q) ||
                h.bookTitle.toLowerCase().contains(q))
            .toList();

    final booksById = {for (final b in widget.books) b.id: b};

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        children: [
          const Text(
            'Buscar',
            style: TextStyle(
              fontFamily: 'serif',
              fontSize: 30,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Livros, autores e grifos',
              prefixIcon: const Icon(Icons.search, color: Colors.white54),
              filled: true,
              fillColor: const Color(0xFF1A1A1E),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          if (matchedBooks.isNotEmpty) ...[
            const SizedBox(height: 22),
            const Text(
              'Livros encontrados',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            ...matchedBooks.map(
              (b) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: SizedBox(
                  width: 38,
                  height: 54,
                  child: BookCoverWidget(book: b, borderRadius: 4),
                ),
                title: Text(b.title),
                subtitle: Text('${b.author} • ${b.statusLabel}'),
                onTap: () => widget.onOpenBook(b),
              ),
            ),
          ],
          const SizedBox(height: 22),
          Row(
            children: [
              const Text(
                'Grifos recentes',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                'Cadernos (${widget.highlights.length})',
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (matchedHighlights.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF141416),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'Nenhum grifo salvo ainda. Ao ler um livro, toque no centro da tela e use o ícone de marcador para salvar trechos e notas.',
                style: TextStyle(color: Colors.white54, fontSize: 13),
              ),
            )
          else
            ...matchedHighlights.map((h) {
              final book = booksById[h.bookId];
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF141416),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: Color(h.colorValue).withValues(alpha: 0.42),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        h.excerpt,
                        style: const TextStyle(
                          fontFamily: 'serif',
                          fontSize: 14,
                          height: 1.4,
                          color: Color(0xFFF3E2C7),
                        ),
                      ),
                    ),
                    if (h.note.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        h.note,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (book != null) ...[
                          SizedBox(
                            width: 18,
                            height: 24,
                            child: BookCoverWidget(
                              book: book,
                              borderRadius: 2,
                              showGloss: false,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            '${h.bookTitle} · Página ${h.pageIndex + 1}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white54,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline,
                              size: 18, color: Colors.white38),
                          onPressed: () async {
                            await DatabaseService.instance.deleteHighlight(h.id);
                            widget.onRefresh();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
