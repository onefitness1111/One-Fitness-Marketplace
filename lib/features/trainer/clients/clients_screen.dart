import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/providers/trainer_providers.dart";
import "roster_bar.dart";
import "trainer_view.dart";

/// Mirrors the "Clients" section of App.jsx: RosterBar up top to pick a
/// client, TrainerView below for whichever one is active.
///
/// Choosing a card on this tab grows the profile out of that card. Opening
/// the tab from somewhere else is animated by the shell, which has already
/// claimed the flight, so the profile appears with that transition.
class ClientsScreen extends ConsumerStatefulWidget {
  const ClientsScreen({super.key});

  @override
  ConsumerState<ClientsScreen> createState() => _ClientsScreenState();
}

class _ClientsScreenState extends ConsumerState<ClientsScreen> {
  MorphOrigin? _origin;
  String? _seenId;

  @override
  Widget build(BuildContext context) {
    final activeId = ref.watch(selectedClientIdProvider);
    if (activeId != _seenId) {
      final previous = _seenId;
      _seenId = activeId;
      final armed = MorphFlights.takeArmed();
      if (armed != null) {
        _origin = armed;
      } else if (previous == null && activeId != null) {
        // The shell already used this flight to open the Clients tab.
        _origin = null;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const RosterBar(),
        Expanded(
          child: FluidDetailSwitch(
            origin: _origin,
            token: activeId,
            detail: activeId == null
                ? null
                : CrispEntrance(
                    child: TrainerView(key: ValueKey(activeId), clientId: activeId),
                  ),
            child: const Padding(
              padding: EdgeInsets.all(18),
              child: HintBox(text: "Select a client above to view their profile."),
            ),
          ),
        ),
      ],
    );
  }
}
