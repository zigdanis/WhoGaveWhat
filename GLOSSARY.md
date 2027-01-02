# Who Gave What

The app remembers who gave what to whom, and infers an icon and an approximate price from a gift's name.

## Language

**Agent access**:
Letting the person's AI agents view and change the journal while the app is closed. The person turns it on with a passkey, and from then on the phone and the server hold equal copies of the journal, without photos and birthdays. The server's copy is encrypted with a key that only the passkey gives.
_Avoid_: Cloud sync, account

**Agent key**:
A key the person makes in the app for one agent that cannot open the sign-in page. It both lets the agent in and opens the encrypted copy, so it is shown once and stored nowhere.
_Avoid_: Token, API key, password

**Backup file**:
The `.whogavewhat` file the user exports from Settings or picks to restore from: one backup with its photos inside. Export never writes a file larger than import will read.
_Avoid_: Export file

**Celebration**:
What goes off on a page of the year review: fireworks or confetti. Sharing, closing or leaving the app ends it, and that page stays quiet until another page is turned to.

**Earlier copy**:
The backup an install wrote before its latest one, kept in the same iCloud folder. It gets its own row in the restore list only when the latest copy is empty or cannot be restored whole, and Home never offers that row. When the latest copy cannot be read at all, it stands in for it.
_Avoid_: Previous backup, old backup

**Copy set aside**:
A copy of the whole journal put into iCloud just before the app applies deletions made by agents. It has a folder of its own and its own label in the restore list, and it is never the install's backup nor offered on Home.
_Avoid_: Snapshot, agent backup

**Inference name**:
The gift name an icon and price inference is for, without the whitespace around it. Changing only that whitespace does not make it another name.
_Avoid_: Trimmed name

**Late icon**:
An inferred icon that arrives after its gift was saved. It still fits the gift while the gift has the **Inference name** the icon was asked for and no hand-picked icon.

**Pending change**:
A difference between the journal and its **Synced records** that the server does not have yet, with the time it was first noticed. The later of a pending change and an agent's change wins.
_Avoid_: Dirty record, outbox

**Rating request**:
Asking for an App Store rating through the system sheet. It is pending from the new gift that makes this the moment until it is presented, skipped or cancelled by a **Setback** or by leaving the app.

**Setback**:
A failed gift save, or a gift or person deletion whether it worked or not. It rules out a **Rating request** until the app next comes back from the background.

**Synced records**:
The people and gifts as the phone and the server last agreed on them. What to send is the difference between the journal and these.
_Avoid_: Shadow copy, base
