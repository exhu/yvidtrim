# Single styling module `yguilib/style.d`

Gather the look of all built-in yguilib widgets in
`yguilib/source/yguilib/style.d` (module `yguilib.style`), so reskinning can
be built later. From the TODO.md "styles" item.

Decisions:
- Move whole `*Style` structs and loose constants; no runtime theme.
- Pure refactor: every value stays identical, near-duplicates are not merged.

Each phase builds and passes on its own.

| Phase                          | Content                       | Status  |
|--------------------------------|-------------------------------|---------|
| [styles-01](styles-01.md)      | `style.d`, component styles   | done    |
| [styles-02](styles-02.md)      | control and dialog styles     | done    |
| [styles-03](styles-03.md)      | primitives, literals, docs    | done    |
