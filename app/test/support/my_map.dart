/// A made-up map in the shape Google My Maps exports: a layer per GPX file,
/// each with start and end pins, one line, and pins named after the angler.
final madeUpMap = '''
<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Made-up Day</name><description/>
${_layer('5:40 PM', -37.0, ['Jase', 'Jase'])}
${_layer('5:50 PM', -37.01, ['Matt'])}
</Document></kml>'''
    .trim();

String _layer(String at, double lat, List<String> pins) {
  final when = 'Saturday, February 25, 2023, $at AEDT';
  String pin(String name, double lon, [String desc = '']) =>
      '<Placemark><name>$name</name><description>$desc</description>'
      '<Point><coordinates>$lon,$lat,0</coordinates></Point></Placemark>';
  final line = [for (var i = 0; i <= 10; i++) '${149 + i * 0.002},$lat,0'].join('\n   ');
  return '<Folder><name>track.gpx</name>'
      '${[for (final p in pins) pin(p, 149.0101)].join()}'
      '${pin('Start of The Track', 149, when)}${pin('End of The Track', 149.02, when)}'
      '<Placemark><name>The Track</name><description><![CDATA[Statistics computed from imported data<br><br>$when'
      '<br>Distance: 1.1 miles<br>Duration: 10 minutes and 0 seconds<br>Average Speed: 6.6 mph]]></description>'
      '<LineString><tessellate>1</tessellate><coordinates>\n   $line\n</coordinates></LineString></Placemark></Folder>';
}
