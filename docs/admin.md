# Admin panel

Admins get an **Admin** entry: on the web in their profile's Settings view (Account group), in the iOS and Android apps in the main room. The panel has five tabs:

- **Players**: every account in one table, newest first (up to 500; above that a note says how many are not shown): name, created, last seen, games, admin, and for an old name what it points at ("into X" for a merged account, "renamed to X" for a rename).
  - Click a column header to sort; type in **Filter by name** to narrow it as you type.
  - Per player: **Reset link** (a one-time password link, see below) and a **More** menu: **Rename…**, **Make admin…**, then the destructive ones: **Sign out everywhere…** (revokes every saved session and signs out live connections, including the iOS app), **Remove admin…**, **Delete account…**.
  - An old (merged or renamed) name offers only **Show X** and **Delete…**.
- **Merge**: find look-alike names, preview a merge of duplicate accounts (the same plan `scripts/merge-accounts.js` prints), type the kept account's name to confirm, apply. If anything changed since the preview, the merge is refused and you preview again.
- **Reports**: player reports, newest first; resolve or dismiss with a note; open the reported player.
- **Admins**: who is an admin; remove one. The last admin can never remove their own flag.
- **Audit**: every admin action (who, what, target, when, result), newest first.

Every admin request is checked against the database on the server (the menu entry is only display), and everything is written to the audit log. Destructive actions ask for confirmation.

## Deleting an account (More → Delete account…)

- Does what the player's own Delete account does: they are signed out everywhere, their stats, leaderboard row, pictures and saved sessions are deleted, their name shows as `[deleted]` in past games, they are removed from other players' block lists (a player's own Delete account keeps other players' blocks, so nobody can clear a block by deleting and signing up again with the same name), any open reset link is cancelled, and the old names merged into the account are deleted too.
- Reports by or about them are kept, marked "account deleted".
- The name stays reserved for 30 days, then becomes free for a new sign-up. To free it sooner, delete its row (**Delete…**).
- You type the account's name to confirm.
- It is refused for an admin (remove their admin first), for yourself (use Delete account on your own profile) and for a player in a game, tournament or the draw (try again when it is over).

## Deleting an old name (Delete… on a merged or renamed row)

Removes only that name: the account it points at keeps its games and stats (if the freed name is later signed up again and merged into the same account, its stats are added). It is refused for the old name of a rename that has not finished (finish it first). Signing in as the old name then no longer says which account to use, and anyone can sign up with it. Old names are kept by default so a player who signs in with one is told where their account went.

## Renaming an account (More → Rename…)

- Type the new name, then type it again to confirm.
- It follows the sign-up rules (3-20 letters, numbers, spaces and `_ - .`, starting with a letter or number) and must not be taken, ignoring capital letters, by any account or old name.
- The player is signed out everywhere (refused while they are in a game, tournament or the draw); they sign in again with the new name and the same password.
- Their games, stats, reports and block lists move to the new name.
- Any open reset link for them is cancelled.
- The old name stays behind, reserved, as a redirect: signing in with it and the account's password says "This account is now called X. Sign in as X." Nobody else is told the new name (a wrong password gets the usual "Invalid username or password!", a sign-up gets "That name is taken.", and the old name's profile is not found), so a player renamed to get away from someone is not found again through the old name.
- Games they played with others do show the new name.
- Delete the old name later to free it.
- You cannot rename your own account here (it would sign you out mid-way); ask another admin.
- If a rename stops partway (a database error), the message says to rename again with the same names; the account's row also shows **rename unfinished** with a **Finish rename** button that does that, and the old name cannot be deleted until it is finished.

## Password reset links

- No email is stored, so a reset is a link you text the player: **Reset link** shows `https://<host>/reset#…` once with a **Copy** button.
- It works once, for 24 hours; making a new link cancels the old one, and so do **Sign out everywhere** and `scripts/set-password.js` (use either if a link went to the wrong person).
- The player opens it (it works on phones), chooses a new password, and every device they were signed in on is signed out; they then sign in with the new password on the app or the website.

## Making yourself the first admin (once; after that, use the panel)

Against production, with `MONGO_URI` set as for the server, run the read-only listing first, check the `Database:` line, then apply:

```bash
node scripts/set-admin.js --list            # read-only: current admins
node scripts/set-admin.js YourName          # shows the admins, then asks you to type ADMIN
node scripts/set-admin.js YourName --remove # (asks you to type REMOVE)
```

Then sign in again on the website (or reload it) and the **Admin** entry appears.
