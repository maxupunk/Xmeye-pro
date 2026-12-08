import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../data/repositories/local_device_repository.dart';
import '../widgets/surveillance_zoom_viewer.dart';

/// Aba de Álbum Local replicando `LocalMediaFragment` (fotos capturadas das câmeras).
class AlbumScreen extends StatefulWidget {
  final LocalDeviceRepository repository;

  const AlbumScreen({super.key, required this.repository});

  @override
  State<AlbumScreen> createState() => AlbumScreenState();
}

class AlbumScreenState extends State<AlbumScreen> {
  List<File> _snapshots = <File>[];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    reloadSnapshots();
  }

  Future<void> reloadSnapshots() async {
    setState(() => _isLoading = true);
    final List<File> list = await widget.repository.listSnapshots();
    if (!mounted) {
      return;
    }
    setState(() {
      _snapshots = list;
      _isLoading = false;
    });
  }

  Future<void> _deleteSnapshot(File file) async {
    final String fileName = file.path.split(Platform.pathSeparator).last;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Excluir Captura?'),
        content: Text('Deseja excluir permanentemente a foto "$fileName"?'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: XmeyeColors.recordRed,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      if (await file.exists()) {
        await file.delete();
      }
      await reloadSnapshots();
    } catch (_) {}
  }

  Future<void> _revealInExplorer(File file) async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await Process.run('explorer.exe', <String>['/select,${file.path}']);
    } catch (_) {}
  }

  void _previewImage(File file) {
    final String fileName = file.path.split(Platform.pathSeparator).last;
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(20),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: SurveillanceZoomViewer(
                badgeAlignment: Alignment.bottomCenter,
                child: Image.file(file, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              left: 14,
              top: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  fileName,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
            Positioned(
              right: 10,
              top: 10,
              child: Row(
                children: <Widget>[
                  if (Platform.isWindows)
                    IconButton(
                      tooltip: 'Mostrar no Explorador de Arquivos',
                      icon: const Icon(
                        Icons.folder_open_rounded,
                        color: Colors.white,
                      ),
                      onPressed: () => _revealInExplorer(file),
                    ),
                  IconButton(
                    tooltip: 'Excluir Captura',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: XmeyeColors.recordRed,
                    ),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _deleteSnapshot(file);
                    },
                  ),
                  IconButton(
                    tooltip: 'Fechar',
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Álbum Local (Capturas)'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Atualizar Álbum',
            icon: const Icon(Icons.refresh),
            onPressed: reloadSnapshots,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _snapshots.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.photo_library_outlined,
                        size: 56,
                        color: XmeyeColors.textSecondary,
                      ),
                      SizedBox(height: 12),
                      Text(
                        'Nenhuma foto capturada ainda.',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: XmeyeColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Use o botão "Capturar" na tela de Monitor ao Vivo para salvar snapshots.',
                        style: TextStyle(color: XmeyeColors.textSecondary),
                      ),
                    ],
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _snapshots.length,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 16 / 11,
                  ),
                  itemBuilder: (BuildContext context, int index) {
                    final File file = _snapshots[index];
                    final String name =
                        file.path.split(Platform.pathSeparator).last;
                    return Card(
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _previewImage(file),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Expanded(
                              child: Image.file(
                                file,
                                fit: BoxFit.cover,
                                cacheWidth: 480,
                                errorBuilder: (_, _, _) => const Center(
                                  child: Icon(Icons.broken_image_outlined),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      name,
                                      style: const TextStyle(fontSize: 11),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  InkWell(
                                    onTap: () => _deleteSnapshot(file),
                                    child: const Icon(
                                      Icons.delete_outline,
                                      size: 16,
                                      color: XmeyeColors.recordRed,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

