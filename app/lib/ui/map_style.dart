import 'dart:convert';

/// A MapTiler key, put in at build time (docs/app.md, "Satellite view").
/// It isn't in the repo.
const _maptilerKey = String.fromEnvironment('MAPTILER_KEY');

/// With a key: MapTiler's satellite pictures, about 1 to 2 m a pixel. Without
/// one: EOX's Sentinel-2 cloudless, free for non-commercial use but 10 m a
/// pixel, so a drift is a blur.
const sharpSatellite = _maptilerKey != '';

/// Both sources ask for their credit on the map.
const satelliteCredit = sharpSatellite
    ? '© MapTiler © OpenStreetMap contributors'
    : 'EOxCloudless https://cloudless.eox.at by EOX IT Services GmbH (Contains modified Copernicus Sentinel data 2020)';

const _tiles = sharpSatellite
    ? 'https://api.maptiler.com/tiles/satellite-v2/{z}/{x}/{y}.jpg?key=$_maptilerKey'
    : 'https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2020_3857/default/GoogleMapsCompatible/{z}/{y}/{x}.jpg';

/// The same pictures for the TV review's page, which draws them itself. Closer
/// in than `max` they're scaled up.
final reviewTiles = {
  'url': _tiles,
  'max': sharpSatellite ? 19 : 14, // a walk is about 100 m across
  'credit': satelliteCredit,
  'logo': sharpSatellite ? 'https://api.maptiler.com/resources/logo.svg' : null,
};

/// The trip map's style, written out for MapLibre: pictures from above, on
/// every map with a track (Jason, 2026-12-29: "Yes replace everywhere").
final satelliteStyle = jsonEncode({
  'version': 8,
  'sources': {
    'satellite': {
      'type': 'raster',
      'tiles': [_tiles],
      'tileSize': sharpSatellite ? 512 : 256,
      'maxzoom': sharpSatellite ? 20 : 14, // closer in, the last ones are scaled up
      'attribution': satelliteCredit,
    },
  },
  'layers': [
    {
      'id': 'background',
      'type': 'background',
      'paint': {'background-color': '#16323a'},
    },
    {'id': 'satellite', 'type': 'raster', 'source': 'satellite'},
  ],
});
