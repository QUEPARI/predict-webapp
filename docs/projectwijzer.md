# Predict: gericht onderhoud

- **Beheer:** tournament-management.js laadt score-source.js en admin-operations.js.
- **Vergrendeling:** admin_predict_lock sluit open wedstrijden per toernooi. Dagen gebruiken Europe/Amsterdam. Schrijf predictions_enabled=false én prediction_window_closed=true; de API respecteert die tweede vlag bij tijdwijzigingen.
- **API-status:** admin_predict_api_status leest wc27_poll zonder externe API-aanroep. Opnieuw proberen plant na een fout dezelfde endpoint in; de minuutlimiet blijft gelden.
- **Uitslagen en planning:** cron predict-wc27-betsapi; wc27_bets_claim en wc27_bets_finish. De dagcontrole gebruikt 12:00 Nederlandse tijd. wc27_advance_detached verzorgt de doorplaatsing.
- **Punten:** get_my_match_points, round_scoring en tournament_scoring; controleer additive en replacement.
- **Push:** predict_push.match_finished vult deliveries; predict-push-dispatch verwerkt de wachtrij.
- **Test en publicatie:** bewaar SQL onder supabase/migrations. Test dag, ronde, tijdwijziging en opnieuw sluiten binnen een teruggedraaide transactie. Werk moduleversies door tot index.html en controleer de Pages-run voor de commit op main.
