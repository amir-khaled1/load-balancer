# Commentaire de la vidéo (voix off)

La vidéo est enregistrée sans son ; ce texte sert à la commenter, segment par segment.
Les chiffres entre crochets viennent de notre campagne du 4 décembre : **lire ceux affichés
à l'écran**, ils peuvent légèrement différer d'un essai à l'autre.

---

## 1. Introduction (≈ 30 s)

**À l'écran** : la commande `bash scripts/video.sh` est tapée ; la page live s'ouvre.

- Le service est une API de réseau social : nginx devant **trois instances** du même backend Node.js,
  qui partagent une base PostgreSQL. L'état est en base, donc n'importe quelle instance peut traiter
  n'importe quelle requête.
- Les trois serveurs ne sont **pas identiques** : backend1 et backend2 ont 0,25 CPU, **backend3 en a
  deux fois moins** (0,125). C'est le cas réel d'un parc avec une machine plus ancienne.
- On compare **6 façons de répartir les requêtes** dans nginx. Tout le reste est identique d'un test à l'autre.

## 2. Préparation (accéléré)

**À l'écran** : l'étape « PRÉPARATION », puis « RESSOURCES DES CONTENEURS ».

- Une seule commande lance toute la démonstration. Elle commence par préparer l'environnement : base
  neuve avec 10 000 utilisateurs et 100 000 posts, démarrage des conteneurs, puis vérifications
  automatiques de l'API et des trois instances (lignes OK).
- L'écran suivant affiche les limites CPU appliquées par Docker : 0,25 CPU pour backend1 et backend2,
  **0,125 pour backend3**, deux fois moins.

## 3. Comment on teste (≈ 30 s, pendant le premier test)

**À l'écran** : la page live à gauche, le terminal en haut à droite, `docker stats` en bas à droite.

- **k6** simule des utilisateurs : le trafic **monte progressivement de 50 à 1 500 requêtes par seconde
  en 90 secondes**, avec le mélange de requêtes de l'application (55 % lecture du fil, 25 % lecture d'un
  post, 15 % réactions, 5 % nouveaux posts).
- **Page live** (à gauche, elle se met à jour toute seule) : l'algorithme en cours, le trafic envoyé,
  la répartition des 10 dernières secondes entre les trois instances, et surtout la **courbe de latence**
  qui se dessine **à côté de celles des algorithmes déjà testés** : on voit en direct si l'algorithme
  décroche avant ou après les autres.
- **Terminal** : le titre de chaque étape, la progression de k6, puis la répartition finale du test.
- **En bas à droite** : `docker stats`, le CPU de chaque conteneur. Le pourcentage est rapporté à un cœur :
  backend1 et backend2 plafonnent à **25 %**, backend3 à **12,5 %**.
- Pourquoi une montée en charge : tant que les serveurs sont loin de leur capacité, **tous les algorithmes
  se valent** (nos premiers essais à charge fixe le montraient). La différence apparaît quand le trafic
  approche la capacité : on regarde **à quel moment chaque algorithme décroche**.

## 4. round_robin (≈ 1 min 45)

- L'algorithme par défaut : chaque instance reçoit une requête à tour de rôle. Il ne regarde **rien** de
  l'état des serveurs.
- Les barres restent à **33 / 33 / 33** du début à la fin.
- Quand le trafic monte, backend3 atteint ses 12,5 % de CPU alors que les deux autres ont encore de la
  marge : il ne suit plus, ses requêtes s'accumulent, et **la latence de tout le système s'envole**.
- Résultat : le serveur le plus faible fixe la limite de tout le système
  [≈ 559 req/s servies, p95 ≈ 2,1 s, ≈ 17 700 requêtes abandonnées, 0,4 % d'erreurs].

## 5. least_conn (≈ 1 min 45)

- Envoie chaque requête à l'instance qui a **le moins de requêtes en cours**.
- Au début, même répartition que round_robin. Puis backend3, plus lent, garde ses requêtes plus longtemps :
  son compteur monte, il en reçoit moins. **Sa barre baisse toute seule**, sans aucun réglage.
- Le surplus part vers backend1 et backend2, qui avaient de la marge. Le système ne sature que quand
  **les trois** instances sont pleines.
- Résultat : [≈ 771 req/s servies, soit +38 % avec le même matériel ; p95 ≈ 65 ms au lieu de 2,1 s ;
  aucune erreur ; backend3 ≈ 26 % du trafic].

## 6. ip_hash (≈ 1 min 45)

- Calcule un hachage de l'**adresse IP du client** : un même client va toujours sur la même instance.
  Utile quand une application garde la session d'un utilisateur en mémoire.
- Ici, **une seule barre à 100 %** : k6 envoie tout depuis une seule adresse IP, donc tout le trafic va
  sur une seule instance [dans notre essai : backend3, la plus faible].
- C'est la limite de cet algorithme : il ignore complètement la charge. En réalité, derrière un NAT ou un
  proxy d'entreprise, des milliers de clients partagent une adresse IP, avec le même effet.
- Résultat : le pire de tous [≈ 205 req/s, p95 ≈ 8,5 s, 4,4 % d'erreurs].

## 7. random_least_conn (≈ 1 min 45)

- Combinaison de deux algorithmes : nginx **tire deux instances au hasard** et garde **la moins chargée**
  (« power of two choices »).
- Presque aussi bon que least_conn [p95 ≈ 81 ms, aucune erreur]. Il est un peu moins précis, car il ne
  compare que deux instances sur trois.
- Son intérêt apparaît avec **plusieurs nginx** : avec least_conn pur, ils enverraient tous leurs requêtes
  au même serveur « le moins chargé » au même moment ; le tirage au hasard évite cet effet de troupeau.
  C'est pour cela que c'est un bon réglage par défaut.

## 8. least_conn_weighted (≈ 1 min 45)

- Combinaison : least_conn **plus des poids** 2 / 2 / 1 qui indiquent la puissance de chaque serveur.
  En cas d'égalité, nginx départage en round robin pondéré.
- backend3 reçoit environ **20 %** du trafic, soit exactement sa part de capacité.
- Les poids indiquent la capacité connue à l'avance ; least_conn corrige en direct ce qu'ils n'avaient
  pas prévu [p95 ≈ 63 ms, aucune erreur].

## 9. hybrid (≈ 2 min)

- Combinaison par type de requête : **un algorithme différent selon la route**.
  - `GET /feed`, la requête la plus fréquente et la plus lourde → **random two least_conn** (selon la charge).
  - Les écritures (`POST`) → **hachage sur l'identifiant de l'utilisateur** : un utilisateur reste sur la
    même instance pour ses écritures.
  - Les lectures courtes → **round robin**, suffisant et sans coût.
- **Juste après le test**, l'écran « affinité » le montre : chaque utilisateur est toujours renvoyé vers
  la même instance pour ses écritures, alors que les lectures tournent backend1 → 2 → 3.
- Contrairement à ip_hash, l'affinité porte sur l'**identifiant de l'utilisateur** : elle reste correcte
  derrière un NAT.
- Résultat : le meilleur de la campagne [p95 ≈ 36 ms, moins de 100 abandons, aucune erreur].

## 10. Résultats et conclusion (≈ 1 min 30)

**À l'écran** : le tableau comparatif dans le terminal, puis la page de courbes finale qui s'ouvre.

- **Premier graphique, la latence au fil de la montée en charge** : la courbe rouge, round_robin, décolle
  bien avant les autres. Plus une courbe décolle tard, plus l'algorithme encaisse de trafic.
- **Deuxième graphique, la part envoyée à backend3** : round_robin reste à un tiers quoi qu'il arrive ;
  les algorithmes qui suivent la charge la réduisent dès que backend3 se remplit.
- **Conclusion** :
  - à faible charge, tous les algorithmes se valent ;
  - quand le trafic approche la capacité et que les serveurs sont inégaux, les algorithmes qui tiennent
    compte de la charge servent **environ 38 % de trafic en plus avec le même matériel**, sans erreur ;
  - round_robin ne convient qu'à des serveurs identiques ; ip_hash est à éviter quand des clients partagent
    une adresse IP ;
  - nous retenons la configuration **hybride** quand on connaît bien les types de requêtes, et
    **random two least_conn** comme réglage par défaut.
- **Ouverture** : nginx est maintenant le seul point de passage. S'il tombe, tout tombe : sa redondance
  est l'étape suivante.
