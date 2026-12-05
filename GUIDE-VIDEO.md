# Guide : faire la vidéo de démonstration

Tout est automatisé : **une seule commande** lance la préparation, les 6 algorithmes l'un après
l'autre, puis affiche le tableau et les courbes finales. Rien à taper ni à cliquer pendant la vidéo.
Le texte de la voix off est dans **COMMENTAIRE-VIDEO.md**.

---

## 0. À avoir sur la machine

- Docker (avec `docker compose`), lancé
- k6 : `k6 version` doit répondre (sinon, installation Ubuntu/WSL ci-dessous)
- python3 et curl (déjà présents sur Ubuntu/WSL en général)
- OBS Studio (gratuit) pour enregistrer l'écran

Installer k6 sur Ubuntu / WSL :

```bash
curl -fsSL https://dl.k6.io/key.gpg | sudo gpg --dearmor -o /usr/share/keyrings/k6-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/k6-archive-keyring.gpg] https://dl.k6.io/deb stable main" | sudo tee /etc/apt/sources.list.d/k6.list
sudo apt-get update && sudo apt-get install -y k6
```

Le port **8080** (l'API) doit être libre.

---

## 1. Ce que montre la démo

- nginx répartit les requêtes entre **3 instances** du backend : backend1, backend2, backend3.
- **backend3 a 2 fois moins de CPU** que les autres, comme une machine plus ancienne dans un parc.
- Chaque algorithme subit la **même montée en charge** : le trafic monte de 50 à 1 500 requêtes/s
  en 90 s, avec le même mélange (55 % lecture du fil, 25 % lecture d'un post, 15 % réactions, 5 % publications).
- **L'idée** : à faible trafic, tous les algorithmes se valent. La différence apparaît quand le trafic
  approche la capacité des serveurs : on regarde **à quel moment chaque algorithme décroche**.

| Algo | En une phrase |
|---|---|
| `round_robin` | Chacun son tour, sans regarder la charge |
| `least_conn` | Va au serveur qui a le moins de requêtes en cours |
| `ip_hash` | Même adresse IP → toujours le même serveur |
| `random_least_conn` | Tire 2 serveurs au hasard, garde le moins chargé |
| `least_conn_weighted` | least_conn + poids 2/2/1 (backend3 plus faible) |
| `hybrid` | Un algo par type de requête (fil, écritures, lectures) |

---

## 2. Répétition (sans enregistrer, une fois)

```bash
git pull
bash scripts/video.sh
```

Environ 15 min. Vérifier que tout se déroule sans ERREUR et que la page de courbes finale est cohérente
(la courbe rouge de round_robin décolle avant les autres).

---

## 3. Disposer l'écran

```
┌───────────────────────────────┬──────────────────────────┐
│                               │                          │
│  Navigateur : page live       │  Terminal 1              │
│  (s'ouvre toute seule,        │  bash scripts/video.sh   │
│   se met à jour seule)        │                          │
│                               ├──────────────────────────┤
│                               │  Terminal 2              │
│                               │  docker stats            │
└───────────────────────────────┴──────────────────────────┘
```

- **Terminal 2**, à lancer avant l'enregistrement :
  `docker stats --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}"`
- **Navigateur** : `video.sh` ouvre lui-même la page live (`results/live.html`) au démarrage.
  Il suffit de placer la fenêtre à gauche. La page se recharge toute seule toutes les 2 s.
  Si elle ne s'ouvre pas : ouvrir `results/live.html` à la main dans le navigateur.

Agrandir la police des terminaux, couper les notifications.

---

## 4. Enregistrer

1. Lancer `docker stats` dans le terminal 2.
2. Démarrer l'enregistrement OBS (écran entier).
3. Dans le terminal 1, taper :

   ```bash
   bash scripts/video.sh
   ```

4. **Ne plus rien toucher.** Le script enchaîne tout seul, avec un titre et une courte pause entre
   chaque étape :
   - **Préparation** (`setup.sh`) : base neuve, démarrage, vérifications OK une par une ;
   - **les 6 algorithmes**, chacun avec son titre, sa montée en charge et sa répartition finale ;
   - **l'affinité de hybrid** (chaque utilisateur reste sur la même instance pour ses écritures) ;
   - **le tableau comparatif**, puis la **page de courbes finale** qui s'ouvre dans le navigateur.
5. À la fin (« FIN DE LA DÉMONSTRATION »), faire défiler lentement la page de courbes finale,
   puis arrêter l'enregistrement.

**Noter l'heure de début de chaque segment** dans la vidéo (ex. 02:15 round_robin) et l'envoyer avec
la vidéo : celui qui commente saura où placer chaque partie.

Ce qu'on voit sur la page live pendant chaque test :
- l'algorithme en cours et le trafic envoyé à cet instant ;
- la répartition des 10 dernières secondes entre les 3 instances ;
- la **courbe de latence** de l'algorithme en cours, qui se dessine **à côté de celles des algorithmes
  déjà passés** : on voit en direct s'il décroche avant ou après les autres ;
- la part du trafic envoyée à backend3.

---

## 5. Si besoin

| Problème | Solution |
|---|---|
| Une étape de `setup.sh` affiche ERREUR | Lire le message, corriger, relancer `bash scripts/video.sh` |
| La page live ne s'ouvre pas | Ouvrir `results/live.html` à la main dans le navigateur |
| Tout casse dès le début de la montée | Réduire le maximum : `MAX=800 bash scripts/video.sh` |
| Rien ne casse, même round_robin | Augmenter le maximum : `MAX=2500 bash scripts/video.sh` |
| Ne refaire que certains algos | `ALGOS="round_robin least_conn" bash scripts/video.sh` |
| Lancer un seul algo à la main | `bash scripts/demo.sh least_conn` |
| Voir le tableau de bord k6 officiel | `K6_LIVE=1 bash scripts/demo.sh least_conn`, ouvrir `http://localhost:5665` (k6 attend alors que l'onglet soit fermé pour se terminer) |
| Rouvrir les courbes finales | `explorer.exe "$(wslpath -w results/resultats.html)"` |
| Tout arrêter | Ctrl+C, puis `docker compose down` |

Les anciens résultats ne sont jamais effacés : à chaque lancement, `video.sh` les déplace dans
`results-avant-<date>/`.

Résultats d'une session dans `results/` : `comparaison.md` (tableau), `resultats.html` (courbes),
et un rapport k6 détaillé par algorithme (`<algo>.html`).
