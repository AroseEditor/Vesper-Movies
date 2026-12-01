import 'package:dio/dio.dart';

import '../../../models/provider_kind.dart';
import '../../../models/release.dart';
import '../../cloudflare/cf_browser_proxy.dart';
import '../link_source.dart';

const _base = 'https://play4u.org';
const _streamHeaders = {'Referer': '$_base/'};

class Play4uSource extends LinkSource {
  Play4uSource(super.web);

  @override
  ProviderKind get kind => ProviderKind.play4u;

  @override
  Future<List<Release>> find(LinkQuery query, {CancelToken? cancel}) async {
    final imdbId = query.imdbId;
    if (imdbId == null || imdbId.isEmpty) return const [];

    final path = query.isEpisode
        ? '/series/$imdbId/s-${_pad(query.season)}/ep-${_pad(query.episode)}'
        : '/watch/$imdbId';

    const expression = '''
      (function(){
        try {
          var play = window.__PA_PLAY__;
          if (!play || !play.ok) return '';
          var url = (play.item && play.item.video_url) ||
                     (play.streams && play.streams[0] && play.streams[0].m3u8_url) || '';
          return url;
        } catch (e) { return ''; }
      })()
    ''';

    final videoUrl = await CfBrowserProxy.instance.evaluateOnPage('$_base$path', expression);
    if (videoUrl == null || videoUrl.isEmpty) return const [];

    return [
      Release(
        kind: kind,
        filename: 'Play4u',
        mirrors: [
          SourceMirror(
            label: 'Play4u',
            url: '$videoUrl#.m3u8',
            headers: _streamHeaders,
            directFile: true,
          ),
        ],
      ),
    ];
  }
}

String _pad(int value) => value.toString().padLeft(2, '0');
