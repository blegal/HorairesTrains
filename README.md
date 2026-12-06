# Horaires Trains

Application macOS native (SwiftUI, macOS 14 ou plus) qui affiche dans une seule fenêtre les quatre panneaux du trajet,
ou les départs et arrivées de n'importe quelle gare.

Trois onglets (⌘1, ⌘2, ⌘3), mémorisés :

- **Mon trajet** : chaque panneau ne garde que les trains qui desservent aussi l'autre gare du panneau
  (et seulement ceux du filtre, s'il y en a un) ;
- **Tous les trains** : tout le tableau des gares du trajet, les trains du trajet surlignés en jaune ;
- **Gare** : départs et arrivées, côte à côte, d'une gare au choix. « Changer de gare » ouvre une recherche parmi
  les quelque 3 400 gares desservies (accents, majuscules et tirets indifférents ; Entrée choisit la première).

Aller (Laval → Rennes → Plouaret-Trégor) :

| Départs · Laval (vers Rennes)           | Arrivées · Rennes (depuis Laval)           |
|-----------------------------------------|--------------------------------------------|
| Départs · Rennes (vers Plouaret-Trégor) | Arrivées · Plouaret-Trégor (depuis Rennes) |

Retour (Plouaret-Trégor → Guingamp → Laval) :

| Départs · Plouaret-Trégor (vers Guingamp) | Arrivées · Guingamp (depuis Plouaret-Trégor) |
|-------------------------------------------|----------------------------------------------|
| Départs · Guingamp (vers Laval)           | Arrivées · Laval (depuis Guingamp)           |

- **Aller / Retour** (onglets Mon trajet et Tous les trains) passe d'un trajet à l'autre. Le choix est mémorisé.
- **◀ Aujourd'hui Vendredi ▶** change de jour ; « Vendredi » va à ce vendredi ou au suivant.
- **Clic sur un train** : sa fiche s'ouvre, avec la gare de départ, le terminus et tous ses arrêts
  (heures d'arrivée et de départ, retards temps réel, arrêts non desservis). La gare du panneau est en jaune,
  celles du trajet (ou la gare de l'onglet Gare) en gras.
- **Filtre par numéro** : dans la case « N° de train », tapez un ou plusieurs numéros séparés par des virgules
  (`8642, 855830`) : dans l'onglet « Mon trajet », seuls ces trains restent dans les panneaux. La case passe en jaune
  tant qu'un filtre est actif ; la croix l'efface. Le filtre est mémorisé.
- **Choisir les trains à la souris** : dans les onglets « Tous les trains » et « Gare », tous les trains restent affichés et ceux du filtre
  portent une icône jaune ; un clic droit sur un train l'ajoute au filtre, un second l'en retire.
- **Sons pour les trains du filtre** (menu Présentation, activés par défaut) :
  - *retard* (son d'alerte) : un train du filtre prend du retard, son retard augmente, ou il est supprimé.
    Le premier relevé sert de référence : pas de son au lancement pour un retard déjà connu ;
  - *arrivée* (petit jingle) : un train du filtre arrive à une gare de descente (gare d'un panneau
    « Arrivées » : Rennes et Plouaret-Trégor à l'aller, Guingamp et Laval au retour), à l'heure temps réel estimée.

  L'alerte s'affiche aussi dans la barre d'état. Les sons livrés avec l'app sont dans `Resources/Sounds/` ; chacun peut être remplacé
  par un fichier de votre choix dans les Réglages (voir plus bas). Tant qu'un train du filtre a encore un arrêt à venir dans la
  journée, le temps réel reste relu chaque minute, même fenêtre cachée.
- Retards en orange avec l'heure réelle, trains supprimés barrés en rouge, messages de perturbation sous la destination.
- ⌘R actualise ; ⇧⌘R retélécharge l'horaire théorique.

## Données (sans clé)

Open data SNCF publié sur transport.data.gouv.fr :

- horaire théorique GTFS (TGV, Intercités, TER), environ 6 Mo, vérifié une fois par jour par requête conditionnelle
  (ETag : rien n'est retéléchargé s'il n'a pas changé), puis analysé en 0,2 s. Tous les trains sont gardés
  (environ 62 000 circulations, 545 000 arrêts), pour que l'onglet Gare fonctionne pour n'importe quelle gare ; les
  identifiants GTFS, longs de 120 caractères, sont remplacés par une empreinte de 64 bits. Le résultat tient dans un
  cache binaire de 10 Mo (`~/Library/Caches/HorairesTrains/horaires.bin`), relu en 50 ms, soit environ 20 Mo de
  mémoire. L'archive et les fichiers décompressés sont effacés après analyse ;
- temps réel GTFS-RT (retards, suppressions, trains ajoutés) relu chaque minute, alertes toutes les 5 minutes.
  L'analyse est sautée si l'horodatage du flux n'a pas changé.

Quand la fenêtre n'est pas visible (masquée, réduite, autre bureau), l'application ne fait plus rien : ni réseau,
ni calcul, ni horloge, sauf si les sons sont activés et qu'un train du filtre circule encore dans la journée : le
temps réel est alors relu chaque minute pour les alertes. Elle se remet à jour dès qu'elle réapparaît.

Les numéros de voie ne sont publiés ni dans ces données ouvertes (GTFS, GTFS-RT) ni par l'API SNCF à clé.

## Réglages (⌘,)

- **Clé de l'API SNCF** (facultative, gratuite : https://numerique.sncf.com/startup/api/token-developpeur/).
  Saisie dans un champ masqué, rangée dans le trousseau macOS (service `local.HorairesTrains`), jamais dans les
  préférences ni dans le dépôt. « Enregistrer et tester » la vérifie sur une requête légère à api.sncf.com.
  Elle n'est pas encore utilisée pour l'affichage. L'API à clé ne fournit pas non plus les voies.
  Fin 2026, la page de demande de clé (numerique.sncf.com) ne répond plus ; l'API elle-même reste en service.
- **Sons** : activation des alertes et, pour chacun des deux sons (retard, arrivée), « Écouter », « Changer… »
  (choix d'un fichier mp3, m4a, wav, aiff ou caf, copié dans `~/Library/Application Support/HorairesTrains/`
  sous le nom `retard.*` ou `arrivee.*`) et « Son d'origine ».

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

Sons (Pixabay, licence de contenu Pixabay, libres de droits) :
- `Resources/Sounds/retard.mp3` : « warning », par tithuh ;
- `Resources/Sounds/arrivee.mp3` : « good result », par freesound_community.
