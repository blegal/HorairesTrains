# Horaires Trains

Application macOS native (SwiftUI, macOS 14 ou plus) qui affiche dans une seule fenêtre les quatre panneaux du trajet.

Aller (Laval → Rennes → Plouaret-Trégor) :

| Départs · Laval (vers Rennes)           | Arrivées · Rennes (depuis Laval)           |
|-----------------------------------------|--------------------------------------------|
| Départs · Rennes (vers Plouaret-Trégor) | Arrivées · Plouaret-Trégor (depuis Rennes) |

Retour (Plouaret-Trégor → Guingamp → Laval) :

| Départs · Plouaret-Trégor (vers Guingamp) | Arrivées · Guingamp (depuis Plouaret-Trégor) |
|-------------------------------------------|----------------------------------------------|
| Départs · Guingamp (vers Laval)           | Arrivées · Laval (depuis Guingamp)           |

- **Aller / Retour** passe d'un trajet à l'autre. Le choix est mémorisé.
- **◀ Aujourd'hui Vendredi ▶** change de jour ; « Vendredi » va à ce vendredi ou au suivant.
- **Mon trajet / Tous les trains** : par défaut, chaque panneau ne garde que les trains qui desservent aussi
  l'autre gare du panneau ; « Tous les trains » montre tout le tableau de la gare, le trajet surligné en jaune.
- **Clic sur un train** : sa fiche s'ouvre, avec la gare de départ, le terminus et tous ses arrêts
  (heures d'arrivée et de départ, retards temps réel, arrêts non desservis). La gare du panneau est en jaune,
  celles du trajet en gras.
- **Filtre par numéro** : dans la case « N° de train », tapez un ou plusieurs numéros séparés par des virgules
  (`8642, 855830`) : en mode « Mon trajet », seuls ces trains restent dans les panneaux. La case passe en jaune
  tant qu'un filtre est actif ; la croix l'efface. Le filtre est mémorisé.
- **Choisir les trains à la souris** : en mode « Tous les trains », tous les trains restent affichés et ceux du filtre
  portent une icône jaune ; un clic droit sur un train l'ajoute au filtre, un second l'en retire.
- Retards en orange avec l'heure réelle, trains supprimés barrés en rouge, messages de perturbation sous la destination.
- ⌘R actualise ; ⇧⌘R retélécharge l'horaire théorique.

## Données (sans clé)

Open data SNCF publié sur transport.data.gouv.fr :

- horaire théorique GTFS (TGV, Intercités, TER), environ 6 Mo, vérifié une fois par jour par requête conditionnelle
  (ETag : rien n'est retéléchargé s'il n'a pas changé), puis réduit aux trains qui passent par l'une des quatre gares.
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
