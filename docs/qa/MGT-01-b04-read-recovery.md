# B04 configuration read recovery

Status: REVIEW. Base PR115 exact `c2ac9c591b5cfa71bd01ec753bcb5168672e3ed8` / tree `6175a01772e7a29359d798f1af1cebb79a667ba9`, hosted Foundation 4/4 and connected browser PASS. No new API or server mutation.

The category/modifier panel previously assigned a raw reader Future on navigation, refresh or retry. A fast rejection can arrive before the next frame subscribes its FutureBuilder. Capture the failure in a typed nullable result at request creation; null displays the existing retry state, not a successful empty page. Existing selected page, limit, previous-page restoration and draft behavior remain unchanged.

Two new widget cases explicitly flush the immediate rejection before the rebuilt FutureBuilder subscribes: (1) category next-page failure and immediate retry failure, same cursor successful empty response, previous page restores original; (2) modifier refresh failure and retry at the original five-group limit. Existing tests remain. Standalone pinned Dart formatter and git diff checks passed; complete Flutter/runtime validation NOT_RUN locally, hosted CI pending. This does not establish physical or production acceptance or connected authoring.
