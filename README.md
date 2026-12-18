# VFC – Vernouillet Football Club

Application web de gestion des équipes du club (calendrier, présences, effectif, statistiques, messages), avec un sélecteur de catégorie : Vétérans, U15 - U14, U15 F - U14 F, U13 - U12, U13 F - U12 F, U10 - U11, U8 - U9, U6 - U7.

| Fichier | Rôle |
| --- | --- |
| `index.html` | toute l'application |
| `logo.jpg` | logo du club |
| `config.js` | adresse et clé publique du projet Supabase |
| `supa.js` | branchement à la base Supabase |
| `supabase/1-tables.sql` | création de la table et des règles d'accès |
| `supabase/2-donnees.sql` | données de départ (calendriers, classements, effectif vétérans) |
| `supabase/3-code-du-club.sql` | choix ou changement du code du club |
| `supabase/4-dirigeants.sql` | droits de modification réservés aux dirigeants (code dirigeant) |

## Mise en route de Supabase

1. Créez un projet gratuit sur https://supabase.com.
2. **SQL Editor** : collez le contenu de `supabase/1-tables.sql`, cliquez sur **Run**. Recommencez avec `supabase/2-donnees.sql`, puis avec `supabase/3-code-du-club.sql` après y avoir remplacé `VOTRE-CODE` par le code choisi. Enfin `supabase/4-dirigeants.sql` après y avoir remplacé `CODE-DIRIGEANT` par un code différent, réservé aux dirigeants.
3. **Authentication › Sign In / Providers** : activez **Allow anonymous sign-ins**.
4. **Project Settings › API** (ou bouton **Connect**) : copiez la *Project URL* et la clé publique *anon* / *publishable* dans `config.js`. N'y mettez jamais la clé *service_role* ou *secret*.

## Mise en ligne avec GitHub Pages

**Settings › Pages** : *Source* = *Deploy from a branch*, branche `main`, dossier `/ (root)`. L'appli sera à l'adresse `https://<compte>.github.io/<dépôt>/` (dépôt public, ou compte GitHub payant pour un dépôt privé).

## Accès

Chaque téléphone reçoit un compte anonyme. Au premier lancement, l'appli demande le **code du club** : sans lui, on ne voit ni ne modifie rien (10 essais par heure). Le code est stocké haché dans un schéma privé de Supabase. Pour le changer, relancez `supabase/3-code-du-club.sql` avec le nouveau code ; pour obliger tout le monde à le ressaisir, lancez aussi `truncate vfc_private.members;`.

Le choix « Qui êtes-vous ? » reste privé à chaque appareil.

## Dirigeants

Seuls les appareils dirigeants peuvent modifier les données : événements, scores, effectif, buts, classement, et suppression des messages des autres. Un appareil devient dirigeant en entrant le **code dirigeant** dans « Espace dirigeant », en bas de l'appli. Les membres peuvent seulement répondre aux convocations et écrire ou supprimer leurs propres messages. Depuis le même écran, un dirigeant voit la liste des appareils dirigeants et peut en retirer. Pour changer le code dirigeant, lancez `select vfc_private.set_admin_code($$NOUVEAU-CODE$$);`.
