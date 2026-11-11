import Foundation

/// A short original scene bundled with the Mac and iPhone apps, so they're useful from the first
/// launch. Embedded as source (not a resource bundle) so the apps have no bundle-lookup failure modes.
public enum SampleScript {
    public static let fountain = #"""
Title: The Box
Author: Greenroom Sample

INT. KITCHEN - NIGHT

The room is dimly lit, save for the warm glow of a single overhead lamp above the dining table. PARENT sits at the table, scrolling through a phone with one hand, a cooling cup of coffee beside her.

KID (8) stands a few feet away, holding a lopsided, heavily taped cardboard box.

KID
Mom?

PARENT
(without looking up)
Just a second, sweetie. Let me finish this email.

KID
It's not about the email.

PARENT
Everything is about the email right now. What's up?

KID
I made you something.

PARENT finally looks up. She sees the box and sets the phone face-down.

PARENT
You made that? All by yourself?

KID
Grandpa helped with the tape. But the inside is all me.

PARENT
Okay. What's inside?

KID
You have to guess first. That's the rule.

PARENT
(playing along)
Is it... a dinosaur?

KID
No.

PARENT
A tiny elephant who does my taxes?

KID
(giggling)
Mom! No!

PARENT
I give up. You win.

KID
You can't give up. You have to open it.

PARENT takes the box. She peels back layer after layer of tape. Inside: a single folded piece of paper.

PARENT
(reading)
"One free hour of Mom. No phone. Redeemable any time."

A long beat. PARENT looks at KID, then at the phone.

KID
Is it a good present?

PARENT
It's the best present anyone has ever given me.

PARENT slides the phone into a drawer and closes it.

PARENT
I'd like to redeem it. Right now.

EXT. BACKYARD - CONTINUOUS

The two of them lie on the grass, looking up at the stars.

KID
Do you think the stars get lonely?

PARENT
Not tonight.

KID & PARENT
(together)
Not tonight.

FADE OUT.
"""#
}
