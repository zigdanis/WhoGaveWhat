# Who Gave What

The app remembers who gave what to whom, and infers an icon and an approximate price from a gift's name.

## Language

**Backup file**:
The `.whogavewhat` file the user exports from Settings or picks to restore from: one backup with its photos inside. Export never writes a file larger than import will read.
_Avoid_: Export file

**Celebration**:
What goes off on a page of the year review: fireworks or confetti. Sharing, closing or leaving the app ends it, and that page stays quiet until another page is turned to.

**Earlier copy**:
The backup an install wrote before its latest one, kept in the same iCloud folder. It gets its own row in the restore list only when the latest copy is empty or cannot be restored whole, and Home never offers that row. When the latest copy cannot be read at all, it stands in for it.
_Avoid_: Previous backup, old backup

**Inference name**:
The gift name an icon and price inference is for, without the whitespace around it. Changing only that whitespace does not make it another name.
_Avoid_: Trimmed name

**Late icon**:
An inferred icon that arrives after its gift was saved. It still fits the gift while the gift has the **Inference name** the icon was asked for and no hand-picked icon.

**Rating request**:
Asking for an App Store rating through the system sheet. It is pending from the new gift that makes this the moment until it is presented, skipped or cancelled by a **Setback** or by leaving the app.

**Setback**:
A failed gift save, or a gift or person deletion whether it worked or not. It rules out a **Rating request** until the app next comes back from the background.
