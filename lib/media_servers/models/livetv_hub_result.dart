import '../media/media_item.dart';
import 'livetv_program.dart';

class LiveTvHubResult {
  final String title;
  final String hubKey;
  final List<LiveTvHubEntry> entries;

  const LiveTvHubResult({required this.title, required this.hubKey, required this.entries});
}

class LiveTvHubEntry {
  final MediaItem metadata;
  final LiveTvProgram program;

  const LiveTvHubEntry({required this.metadata, required this.program});
}
