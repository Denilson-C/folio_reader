# Folio Reader

Aplicativo de leitura multi-formato para **Android** (tablets e celulares) desenvolvido em **Flutter**, com foco em experiência editorial minimalista, animação de virada de página 3D, leitura em folha dupla na horizontal e sincronização com **Google Drive** (e com servidores **NAS via SMB**), classificação por pastas, capas de CBZ, seleção múltipla e tela de conclusão — sem paywall e sem anúncios.

---

## 📱 Screenshots  

<p align="center">   <img src="docs/screenshots/biblioteca-hqs.jpg" alt="Biblioteca de HQs" width="300"> </p>  <p align="center">   <img src="docs/screenshots/tablet-inicio.jpg" alt="Tela inicial no tablet" width="700"> </p>  <p align="center">   <img src="docs/screenshots/tablet-concluida.jpg" alt="Tela de conclusão no tablet" width="700"> </p>  

---  

## Recursos Principais

### 1. Formatos Suportados
- **Livros:** `EPUB` (parser + paginador próprio adaptado ao tamanho da tela e fonte) e `PDF` (renderização nativa via `android.graphics.pdf.PdfRenderer` em `MainActivity.kt`).
- **HQs e Mangás:** `CBZ` (extração em stream com ordenação natural de páginas e zoom). Arquivos `.cbr` baseados em ZIP também funcionam; `.cbr` em RAR proprietário exibem aviso para conversão.
- **Audiolivros:** `MP3` e `M4B` com player dedicado, mini-player persistente na navegação, controle de velocidade (`0.75x` a `2.0x`) e sleep timer.

### 2. Interface em 4 Abas
- **Início:** Carrossel coverflow 3D com fundo desfocado dinâmico da capa atual, indicador de progresso (`%`) e rastreador de meta diária por dia da semana (`S T Q Q S S D`). Layout responsivo dedicado para orientação **vertical** e **horizontal**.
- **Biblioteca:**
  - Segmentação em **Livros**, **Audiolivros** e **HQs**.
  - Filtros (`Todos`, `Lendo`, `Novos`, `Lidos`), ordenação (`Recente` / `Título`) e alternância entre Grade e Lista.
  - **Empilhamento de Séries:** agrupa volumes da mesma série em capas empilhadas com contador; ao tocar, abre o seletor inferior com capas individuais (estilo iBooks clássico).
  - **Subcategoria Oculta (+18) para HQs:** itens marcados como adulto ficam separados da estante padrão; toque longo na aba **HQs** (ou pelo menu de filtro) alterna a visualização oculta.
  - **Botão `+` (Adicionar):** submenu para importar arquivos do dispositivo, gerenciar **múltiplas pastas vigiadas locais** (varredura recursiva automática) ou explorar/vigiar pastas no **NAS (SMB)**.
- **Buscar:** Pesquisa unificada por títulos, autores e grifos/anotações salvos.
- **Você:** Heatmap anual de dias ativos, conquistas locais, cadernos/grifos, meta diária configurável, tema escuro/claro, estilo da virada de página, backup local em JSON e gerenciamento de servidores NAS.

### 3. Motor de Leitura & Animação 3D
- **Animação Folha 3D (`PageCurlView`):** dobra interativa em branco semitransparente que acompanha a direção do arraste do dedo, além do modo **Deslizar**.
- **Folha Dupla na Horizontal:** exibição automática em duas páginas lado a lado quando o tablet está em paisagem (`largura ≥ 600px`), mantendo a animação 3D.
- **Zonas de Toque Ergonômicas:**
  - **Canto superior esquerdo:** volta uma página.
  - **Borda direita, canto inferior esquerdo e barra inferior:** avança uma página (permite avançar usando apenas a mão esquerda).
  - **Centro:** exibe/oculta o menu de leitura (slider de páginas, grifos, aparência e tema de papel Escuro/Sépia/Claro).

### 4. Sincronização com Google Drive e NAS via SMB (`smb_connect`)
- **Google Drive:** sincronização com o Google Drive, além da conexão com servidores SMB na rede local (suporta usuário/senha, `DOMINIO\usuario`, fallback para `WORKGROUP` e modo convidado/anônimo).
- Senhas armazenadas de forma criptografada com `flutter_secure_storage`.
- Navegador de pastas compartilhadas para download offline e marcação de **múltiplas pastas vigiadas** no NAS.
- **Sincronização bidirecional:** gera e mescla o arquivo `folio_reader_sync.json` diretamente no compartilhamento SMB com progresso de leitura, grifos/cadernos e registro de minutos lidos.

---

## Arquitetura do Projeto

```text
lib/
├── main.dart                         # Inicialização do app e temas claro/escuro
├── models/
│   └── book.dart                     # Modelos Book, HighlightNote, SmbServerConfig e enums
├── services/
│   ├── database_service.dart         # Persistência SQLite (livros, grifos, servidores, logs)
│   ├── preferences_service.dart      # SharedPreferences + FlutterSecureStorage (senhas SMB)
│   ├── import_service.dart           # Importação local, permissão Android e pastas vigiadas
│   ├── epub_service.dart             # Leitura de EPUB, extração de capa e paginação
│   ├── pdf_native_service.dart       # Ponte MethodChannel para PdfRenderer nativo Android
│   ├── comic_service.dart            # Listagem e leitura de imagens CBZ/ZIP
│   ├── audio_player_service.dart     # Player de audiolivros (just_audio) + persistência
│   └── smb_service.dart              # Conexão, navegação, download e sync JSON via SMB
├── widgets/
│   ├── book_cover_widget.dart        # Exibição de capa com brilho de lombada e fallback
│   └── page_curl_view.dart           # Motor de virada de página 3D/Slide e zonas de toque
└── screens/
    ├── main_shell.dart               # Navegação principal em 4 abas + mini-player
    ├── home_screen.dart              # Carrossel 3D e meta diária semanal
    ├── library_screen.dart           # Estante, séries empilhadas, +18 oculto e pastas vigiadas
    ├── search_screen.dart            # Busca de livros e grifos recentes
    ├── profile_screen.dart           # Estatísticas, heatmap, preferências e backup
    ├── book_reader_screen.dart       # Leitor unificado (EPUB/PDF/CBZ) com folha dupla
    ├── audiobook_player_screen.dart  # Tela completa do player de audiolivros
    ├── smb_servers_screen.dart       # Cadastro e teste de servidores NAS SMB
    └── smb_browser_screen.dart       # Navegador de pastas SMB e pastas vigiadas
android/
└── app/src/main/
    ├── AndroidManifest.xml           # Permissões de rede e armazenamento (MANAGE_EXTERNAL_STORAGE)
    └── kotlin/.../MainActivity.kt    # Canais nativos para PdfRenderer e All Files Access
```

---

## Como Compilar e Instalar (Android)

### Pré-requisitos
- **Flutter SDK** (`>= 3.50.0` / Dart `^3.14.3`)
- **JDK 17**
- **Android SDK** (API 34–36)

### Passos
```bash
# 1. Instalar dependências
flutter pub get

# 2. Validar código e testes
flutter analyze
flutter test

# 3. Gerar APK de release
flutter build apk --release
```

O APK será gerado em `build/app/outputs/flutter-apk/app-release.apk`.

Para instalar em um dispositivo conectado via USB (ADB):
```bash
adb install build/app/outputs/flutter-apk/app-release.apk
```

> **Permissão de Pastas Vigiadas (Android 11+):** Ao tocar em **Adicionar pasta** ou **Varrer agora** na Biblioteca, o Android solicitará a permissão **Acesso a todos os arquivos** para que o app possa ler arquivos `.epub`, `.pdf` e `.cbz` dentro de diretórios como `Documents/`.

---

Desenvolvido por **Denilson Conceição de Oliveira** — [LinkedIn](https://www.linkedin.com/in/denilson-co)
