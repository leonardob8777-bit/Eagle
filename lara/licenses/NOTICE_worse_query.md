# worse_query experimental flag variant

`EagleKamuiBridge.m` includes an explicit class-7 query flag variant based on
[worse_query](https://github.com/forcequitOS/worse_query), commit
`d1540e20cd82b974d891e0551ced6d6aeb570ac2`, by Taj C (forcequit),
Copyright (C) 2026 Taj C.

The upstream source header permits redistribution and modification under GPL
version 3 or later. The repository's GPLv3 license text is included as
`LICENSE_worse_query_GPL3.txt`. Eagle's existing AGPLv3 source and this
experimental GPLv3-derived variant must retain their notices and corresponding
source when distributed. This branch is not a signed or public release.

Eagle does not copy worse_query's destructive `Library/Caches` cleanup. Both
class-7 variants share Eagle's backup, restoration, PosterBoard access probe,
one-descriptor installer, and selective receipt. The variant is not an
independent sandbox escape and has no Eagle device result yet.
