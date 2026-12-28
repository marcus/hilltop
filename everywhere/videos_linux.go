//go:build !server

package main

// #cgo pkg-config: webkitgtk-6.0
// #include <webkit/webkit.h>
//
// static gboolean (*usual)(WebKitWebView*, WebKitPolicyDecision*, WebKitPolicyDecisionType);
// static gboolean decide(WebKitWebView* view, WebKitPolicyDecision* decision, WebKitPolicyDecisionType type) {
// 	if (type != WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) return usual(view, decision, type);
// 	WebKitWebsitePolicies* policies = webkit_website_policies_new_with_policies("autoplay", WEBKIT_AUTOPLAY_ALLOW, NULL);
// 	webkit_policy_decision_use_with_policies(decision, policies);
// 	g_object_unref(policies);
// 	return TRUE;
// }
// static void videos_play(void) {
// 	WebKitWebViewClass* views = g_type_class_ref(WEBKIT_TYPE_WEB_VIEW);
// 	usual = views->decide_policy;
// 	views->decide_policy = decide;
// }
import "C"

// Someone presses play on a card, and only then does a site's player load. By
// itself WebKit would start it without sound, or wait for a second press.
func init() { C.videos_play() }
