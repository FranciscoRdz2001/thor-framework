import 'package:test/test.dart';
import 'package:thor_ui/testing.dart';
import 'package:thor_ui/thor_ui.dart';

const _remote = RemoteImages(
  origins: ['https://cdn.example.com'],
  widths: [320, 640],
);
const _photo = 'https://cdn.example.com/photo.jpg';
const _set =
    'srcset="/_thor/image?w=320&amp;src=https://cdn.example.com/photo.jpg 320w, '
    '/_thor/image?w=640&amp;src=https://cdn.example.com/photo.jpg 640w"';

Future<String> _render(Widget image, {RemoteImages? remote = _remote}) =>
    renderHtml(
      ImageManifestScope(
        manifest: ImageManifest(const {}, remote: remote),
        child: image,
      ),
    );

void main() {
  group('Image.network of a site the server resizes', () {
    test('has its widths as srcset, and the original as src', () async {
      final html = await _render(const Image.network(_photo, width: 300));
      expect(html, contains(_set));
      expect(html, contains('src="$_photo"'));
      expect(html, contains('sizes="(min-width: 300px) 300px, 100vw"'));
    });

    test('a small one lists only what a screen can use', () async {
      final icon = await _render(const Image.network(_photo, width: 26));
      expect(icon, contains('photo.jpg 320w"'));
      expect(icon, isNot(contains('w=640')));
      // `sizes` may draw it wider than `width` says.
      expect(
        await _render(const Image.network(_photo, width: 26, sizes: '50vw')),
        contains(_set),
      );
    });

    test('filling a box, a lazy one asks the browser to measure it', () async {
      const fills = 'sizes="auto, 100vw"';
      expect(
        await _render(
          const Image.network(_photo, width: double.infinity, height: 200),
        ),
        contains(fills),
      );
      expect(
        await _render(
          const Image.network(
            _photo,
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.cover,
          ),
        ),
        contains(fills),
      );
    });

    test('not when it loads at once, or its height is its own', () async {
      for (final image in const [
        Image.network(_photo, width: double.infinity, height: 9, lazy: false),
        Image.network(
          _photo,
          width: double.infinity,
          height: 9,
          priority: true,
        ),
        // `auto` would draw these 150 px tall.
        Image.network(_photo, width: double.infinity),
        Image.network(_photo, width: double.infinity, height: double.infinity),
      ]) {
        final html = await _render(image);
        expect(html, contains('sizes="100vw"'));
        expect(html, contains(_set));
      }
    });

    test('keeps the sizes and the srcSet the app wrote', () async {
      expect(
        await _render(const Image.network(_photo, sizes: '50vw')),
        allOf(contains(_set), contains('sizes="50vw"')),
      );
      expect(
        await _render(
          const Image.network(_photo, width: 300, srcSet: {100: '/a.webp'}),
        ),
        allOf(contains('srcset="/a.webp 100w"'), isNot(contains('/_thor/'))),
      );
    });

    test('stays as it is when its own pixels size it', () async {
      for (final image in const [
        Image.network(_photo),
        Image.network(_photo, width: 300, fit: BoxFit.none),
        Image.network(_photo, width: 300, fit: BoxFit.scaleDown),
      ]) {
        expect(await _render(image), isNot(contains('srcset')));
      }
    });

    test('its dark picture gets them too', () async {
      final html = await _render(
        const Image.network(
          _photo,
          width: 300,
          dark: 'https://cdn.example.com/night.jpg',
        ),
      );
      expect(html, contains(_set));
      expect(
        html,
        contains('w=640&amp;src=https://cdn.example.com/night.jpg 640w'),
      );
    });

    test('priority preloads the same files', () async {
      final html = await renderDocument(
        const ThorApp(
          child: ImageManifestScope(
            manifest: ImageManifest({}, remote: _remote),
            child: Image.network(_photo, width: 300, priority: true),
          ),
        ),
      );
      expect(html, contains('image$_set'));
    });
  });

  test('another site, an SVG, a GIF and an asset stay as they are', () async {
    for (final image in const [
      Image.network('https://other.example/photo.jpg', width: 300),
      Image.network('http://cdn.example.com/photo.jpg', width: 300),
      Image.network('https://cdn.example.com/logo.svg', width: 300),
      Image.network('https://cdn.example.com/moves.GIF?v=2', width: 300),
      Image.network('/images/photo.jpg', width: 300),
      Image.asset('images/photo.jpg', width: 300),
    ]) {
      expect(await _render(image), isNot(contains('srcset')));
    }
  });

  test('without the setting nothing changes', () async {
    const image = Image.network(_photo, width: 300);
    expect(await _render(image, remote: null), await renderHtml(image));
  });
}
