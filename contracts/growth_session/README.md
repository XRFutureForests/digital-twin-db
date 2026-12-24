# growth_session: contract version 1

How a client (the Unreal level) and a growth model talk during a VR session. The model grows a stand the client
sends, step by step; nothing is written to the database. `silva-connector` is the first implementation.

- `growth_session.schema.json` (JSON Schema draft-07): one entry under `definitions` per message.
- `examples/<message>.json`: synthetic messages, one per entry. Tests on both sides read them.

| Endpoint | Request | Reply |
|---|---|---|
| `GET /health` | | 200 `health_reply` |
| `POST /sessions` | `start_request` | 201 `start_reply` |
| `POST /sessions/<session>/next` | empty body | 200 `period_reply` |
| `DELETE /sessions/<session>` | | 204 |
| `POST /suggest` (optional per model) | `suggest_request` | 200 `suggest_reply` |
| any | | 400, 404, 405, 500 `error_reply` |

**Rules the schema cannot say**

- Column and status names are the ones of `public.ue_trees` and `trees.tree_status`. `crown_width_m` is a diameter.
- The client reads `year` from every reply. `step_years` differs by model (SILVA 5, iLand 1).
- A period reply lists every growing tree, plus the trees that died (`dead`) or were cut (`harvested`) in that step, once.
  Carried and dropped trees are named in the start reply only. Its `harvested` is a count.
- To change the marking after some steps, start a new session from the last state: the living trees as `trees`,
  the last `year` as `base_year`, the first session's stand edge as `boundary`.
- A live session repeats itself for the same ids and seed, but does not repeat a stored chain tree by tree: same
  model, other random draw. SILVA draws the growth noise in the order of the ids, and a stored chain uses `tree_id`
  where a session uses `tree_entity_id`.
- An adapter refuses what it cannot do (400 with a reason). It never ignores a setting silently.
- An adapter may add columns and top-level fields to a reply. A client keeps or skips them by name.

**Who checks it:** `tests/automated/unit/test_growth_session_contract.py` (examples against the schema, names against
the database reference data), `silva-connector/tests/testthat/test_contract.R` (the service's replies), and
`XRFF.TwinData.GrowthSession` in the Unreal plugin (parses the examples).

A change that breaks a client is a new `contract_version`.
