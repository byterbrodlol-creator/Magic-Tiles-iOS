# Spectrum track selection layout regression

Reported: changing songs while scrolled down to Tracklist can move the entire list vertically. The hero previously used a minimum height, allowing long titles or metadata to expand it. It now has a fixed layout height for each Dynamic Type setting, and the artist row is one line. The selected track's medal strip remains mounted while switching existing songs; pending metadata resolves against the same track UUID. Cover pulse and Play sweep are unchanged. Sorting and analysis are unchanged.

Device acceptance: scroll to Tracklist; alternate long and short titles, with and without artwork, cached and uncached tracks, Adaptive and Phonon; ensure ordinary selection and analysis completion preserve list position, then verify scrolling, favorites, swipes and long press. Check larger text size and Reduce Motion. Exceptional error messages and explicit sorting/filtering may still legitimately change layout. Requires iPhone runtime verification.
