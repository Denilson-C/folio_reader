import 'package:flutter_test/flutter_test.dart';
import 'package:folio_reader/services/path_classifier.dart';

void main() {
  group('classifyPath', () {
    test('série pela pasta, sem +18 (Ben 10 no NAS)', () {
      final c = classifyPath(
        '/media/HD/Livros/HQs/Ben 10/Ben 10 #01 (2026).cbz',
      );
      expect(c.isAdult, isFalse);
      expect(c.seriesName, 'Ben 10');
    });

    test('+18 solto: adulto, sem série (cai para o título)', () {
      final c = classifyPath('/media/HD/Livros/+18/Wilder-Needs.cbz');
      expect(c.isAdult, isTrue);
      expect(c.seriesName, isNull);
    });

    test('HQs Furry é SFW e não vira série', () {
      final c = classifyPath(
        '/media/HD/Livros/HQs Furry/Another-Wait-Worthwhile.cbz',
      );
      expect(c.isAdult, isFalse);
      expect(c.seriesName, isNull);
    });

    test('+18 com subpasta de série: adulto e série', () {
      final c = classifyPath('/media/HD/Livros/+18/Some Series/vol1.cbz');
      expect(c.isAdult, isTrue);
      expect(c.seriesName, 'Some Series');
    });

    test('marcadores adultos variados, com colchetes e maiúsculas', () {
      for (final folder in ['18+', 'Adulto', '[NSFW]', '(xxx)', 'ADULT']) {
        final c = classifyPath('/Livros/$folder/obra.cbz');
        expect(c.isAdult, isTrue, reason: folder);
        expect(c.seriesName, isNull, reason: folder);
      }
    });

    test('raiz vigiada +18 marca adulto, mas não vira série', () {
      final c = classifyPath(
        '/storage/emulated/0/+18/obra.cbz',
        rootPath: '/storage/emulated/0/+18',
      );
      expect(c.isAdult, isTrue);
      expect(c.seriesName, isNull);
    });

    test('raiz vigiada comum: série só abaixo da raiz', () {
      final comSerie = classifyPath(
        '/storage/emulated/0/HQs/Ben 10/Ben 10 #02.cbz',
        rootPath: '/storage/emulated/0/HQs',
      );
      expect(comSerie.isAdult, isFalse);
      expect(comSerie.seriesName, 'Ben 10');

      final soltoNaRaiz = classifyPath(
        '/storage/emulated/0/HQs/obra-solta.cbz',
        rootPath: '/storage/emulated/0/HQs',
      );
      expect(soltoNaRaiz.isAdult, isFalse);
      expect(soltoNaRaiz.seriesName, isNull);
    });

    test('pastas acima da raiz não contaminam a classificação', () {
      final c = classifyPath(
        '/backup/+18/HQs/Ben 10/Ben 10 #03.cbz',
        rootPath: '/backup/+18/HQs',
      );
      // A raiz é "HQs" (não adulta); o "+18" acima dela é ignorado.
      expect(c.isAdult, isFalse);
      expect(c.seriesName, 'Ben 10');
    });

    test('caminho Windows/SMB com barras invertidas', () {
      final c = classifyPath(r'\\NAS\Livros\HQs\Blacksad\Blacksad #06.cbz');
      expect(c.isAdult, isFalse);
      expect(c.seriesName, 'Blacksad');

      final adulto = classifyPath(r'Livros\+18\Serie X\cap1.cbz');
      expect(adulto.isAdult, isTrue);
      expect(adulto.seriesName, 'Serie X');
    });

    test('só pastas genéricas: sem série, sem adulto', () {
      final c = classifyPath('/storage/emulated/0/Downloads/obra.cbz');
      expect(c.isAdult, isFalse);
      expect(c.seriesName, isNull);
    });

    test('nome do arquivo não classifica', () {
      final c = classifyPath('/Livros/HQs/+18 a verdade.cbz');
      expect(c.isAdult, isFalse);
      expect(c.seriesName, isNull);
    });
  });
}
