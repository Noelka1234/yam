"""Backward-compatible host CLI for Yam's offline artist portrait importer."""
from apps.server.portrait_pack import (
    LICENSES, MAX_PACK_ENTRIES, MAX_PACK_BYTES, MAX_FIELD_LENGTH, REQUIRED,
    install, main, verify, verify_bundle,
)

if __name__ == '__main__':
    main()
