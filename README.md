# Horaires Trains

Application macOS native (SwiftUI, macOS 14 ou plus) qui affiche dans une seule fenêtre les quatre panneaux du trajet :

| Départs · Laval (vers Rennes)          | Arrivées · Rennes (depuis Laval)                  |
|----------------------------------------|---------------------------------------------------|
| Départs · Rennes (vers Plouaret-Trégor) | Arrivées · Plouaret-Trégor (depuis Rennes)        |

- **Aller / Retour** inverse le trajet (Plouaret-Trégor → Rennes → Laval). Le choix est mémorisé.
- **◀ Aujourd'hui Vendredi ▶** change de jour ; « Vendredi » va à ce vendredi ou au suivant.
- **Mon trajet / Tous les trains** : par défaut, chaque panneau ne garde que les trains qui desservent aussi
  l'autre gare du panneau ; « Tous les trains » montre tout le tableau de la gare, le trajet surligné en jaune.
- Retards en orange avec l'heure réelle, trains supprimés barrés en rouge, messages de perturbation sous la destination.
- ⌘R actualise ; ⇧⌘R retélécharge l'horaire théorique.

## Données (sans clé)

Open data SNCF publié sur transport.data.gouv.fr :

- horaire théorique GTFS (TGV, Intercités, TER), environ 6 Mo, vérifié une fois par jour par requête conditionnelle
  (ETag : rien n'est retéléchargé s'il n'a pas changé), puis réduit aux trains qui passent par les trois gares.
  Le résultat tient dans un cache binaire de 0,8 Mo (`~/Library/Caches/HorairesTrains/horaires.bin`), relu en 2 ms ;
  l'archive et les fichiers décompressés sont effacés après analyse ;
- temps réel GTFS-RT (retards, suppressions, trains ajoutés) relu chaque minute, alertes toutes les 5 minutes.
  L'analyse est sautée si l'horodatage du flux n'a pas changé.

Quand la fenêtre n'est pas visible (masquée, réduite, autre bureau), l'application ne fait plus rien : ni réseau,
ni calcul, ni horloge. Elle se remet à jour dès qu'elle réapparaît.

## Construction et signature

```bash
Tools/make-local-cert.sh   # une seule fois par Mac : certificat « Local Code Signing » commun à toutes les apps
./build.sh                 # produit build/HorairesTrains.app, signée avec ce certificat (sinon ad hoc)
./build.sh --install       # et la copie dans ~/Applications
```

La signature par un certificat local stable garde la même identité d'un build à l'autre (`local.HorairesTrains`) :
macOS ne redemande pas les autorisations à chaque compilation.

Chronométrage : `open --env HORAIRES_PROFILE=1 --stderr /tmp/perf.txt build/HorairesTrains.app`.

## Crédits

Application écrite par Bertrand Le Gal avec l'aide de Claude (Anthropic), via Claude Code.
