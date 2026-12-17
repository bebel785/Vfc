-- Choisir (ou changer) le code du club.
-- Remplacez VOTRE-CODE ci-dessous, puis « Run » dans Supabase > SQL Editor.
-- Majuscules/minuscules et espaces au début ou à la fin ne comptent pas.
-- Choisissez au moins 8 caractères, difficiles à deviner (ex. VFC-AMANDIER-2027).
select vfc_private.set_club_code('VOTRE-CODE');

-- Après un changement de code, les téléphones déjà entrés gardent l'accès.
-- Pour obliger tout le monde à saisir le nouveau code, lancez aussi :
-- truncate vfc_private.members;
