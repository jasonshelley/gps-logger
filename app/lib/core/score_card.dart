import 'replay_link.dart';

/// What the score card sent with a replay link says (lib/ui/score_card.dart):
/// the final score and a one-line result, worked out the same way as the
/// replay page's full-time card (web/replay/index.html), so the two agree.
class ScoreSummary {
  ScoreSummary(this.anglers, this.scores, this.headline, this.winner);
  final List<String> anglers;
  final List<int> scores; // per angler, in [anglers] order
  final String headline; // "Matt takes it", "A draw", "No fish today"
  final int winner; // index into [anglers], or -1 for a draw or no fish
}

ScoreSummary summarise(ReplaySession s) {
  final scores = List<int>.filled(s.anglers.length, 0);
  for (final c in s.catches) {
    if (c.angler >= 0 && c.angler < scores.length) scores[c.angler]++;
  }
  final top = scores.isEmpty ? 0 : scores.reduce((a, b) => a > b ? a : b);
  final leaders = [for (var i = 0; i < scores.length; i++) if (scores[i] == top) i];
  if (top == 0) return ScoreSummary(s.anglers, scores, 'No fish today', -1);
  if (leaders.length > 1) return ScoreSummary(s.anglers, scores, 'A draw', -1);
  return ScoreSummary(s.anglers, scores, '${s.anglers[leaders.first]} takes it', leaders.first);
}
