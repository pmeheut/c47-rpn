# C47 RPN user guide

Notes for users, to be turned into the in-app help and the site's page. Plain language, no
internal names.

## C47 and R47: one calculator or two

C47 RPN runs both the C47 and the R47 software. You pick one in MENU › Calculator, and you can
switch at any time.

**By default they are one calculator.** When you switch, everything that is yours comes with you:

- the stack, including a number you were still typing;
- the registers and named variables;
- your programs;
- MyMenu, your own menus and the settings (display format, angle mode, flags…).

Two things stay with each model, because they depend on where the keys are:

- **Key assignments.** Keys you reassigned with ASN, and the R47's spare key, belong to that
  model's keyboard. Switching does not carry them across. Each model keeps its own and finds them
  again when you come back.
- **The HOME menu.** Each model has a HOME menu made for its own keyboard: it holds the functions
  that model has no key for. The C47's starts with DRG, yˣ, x²…; the R47's with i, i⊙, x!…
  Each model always keeps its own HOME. While you haven't changed MyMenu, it is the first row of
  HOME, so it too follows the model you switch to. Once you have made your own MyMenu, it comes
  with you.

One rare case differs: a program that waits for a key and acts on the key's number. Two keys have
swapped numbers between the models, so such a program may need adjusting.

**Two separate calculators, if you prefer.** Turn off MENU › Calculator › "One calculator for C47
and R47". Each model then keeps its own memory, as two physical calculators would, and switching
leaves the other one exactly as it was.

## Importing a state file

MENU › Import a state file… loads a `.s47` file saved by a C47 or R47, or by this app. The state
you had is kept first in MENU › Saved states, so nothing is lost. Programs written for an older
version that this version can no longer read are left out, and the message after the import names
them.
