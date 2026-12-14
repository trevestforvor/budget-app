// Credit card benefits, annual fee ROI, expiring credits, all-cadence resets, and targeted offers (#/benefits).
import {
  fill, h, api, afterWrite, pageHead, sectionHead, button, tag, money, bigMoney, dateShort, plural, toast, reportError, emptyState, skeleton
} from "./core.js";

const STATE_TONE = {
  redeemed: "good",
  partial: "info",
  pendingCredit: "watch",
  needsEnrollment: "watch",
  unused: "",
  paused: "",
};

const STATE_LABEL = {
  redeemed: "Redeemed",
  partial: "Partial",
  pendingCredit: "Awaiting credit",
  needsEnrollment: "Enroll first",
  unused: "Unused",
  paused: "Paused",
};

const OFFER_TONE = {
  used: "good",
  enrolled: "info",
  available: "",
  expired: "watch",
};

async function postAction(action) {
  const result = await api("/v1/actions", { method: "POST", body: action });
  await afterWrite();
  if (result && result.message) {
    toast(result.message, result.undo ? { action: { label: "Undo", run: () => postAction(result.undo) } } : {});
  }
  return result;
}

function statCard(label, value, detail) {
  return h("div", { class: "card" },
    h("div", { class: "t-eyebrow muted" }, label),
    bigMoney(value, { cents: false }),
    detail ? h("p", { class: "help" }, detail) : null);
}

function benefitRow(st) {
  const b = st.benefit;
  const canToggleManual = st.state !== "paused";
  const isMarked = !!st.manualMark;
  const metaParts = [b.cadence, `${st.daysLeft}d left`, st.expectedAmount ? money(st.expectedAmount, { cents: false }) : null].filter(Boolean);

  return h("div", { class: "row" },
    h("div", { class: "grow" },
      h("div", { class: "row-title" },
        b.name, " ",
        tag(STATE_LABEL[st.state] || st.state, STATE_TONE[st.state] || "")),
      h("div", { class: "cell-sub" }, [b.merchantLabel, ...metaParts].filter(Boolean).join(" · "))),
    h("div", { class: "row-right" },
      h("span", { class: "amount num" }, money(st.remaining, { cents: false }) + " left"),
      canToggleManual ? button(isMarked ? "Clear mark" : (st.state === "redeemed" ? "Mark unused" : "Mark used"), {
        compact: true,
        kind: isMarked ? "quiet" : "secondary",
        onclick: async () => {
          try {
            await postAction({
              type: "markBenefitRedeemed",
              accountID: st.accountID,
              benefitID: b.id,
              periodKey: st.periodKey,
              isRedeemed: st.state !== "redeemed",
              clearsMark: isMarked,
            });
          } catch (error) { reportError(error, "Benefits"); }
        },
      }) : null));
}

function setupSection(summary, hidden = false) {
  const cards = (hidden ? summary.otherCreditCards : summary.ambiguousCreditCards) || [];
  if (!cards.length) return null;
  const templates = summary.templates || [];
  return h("section", { class: "card" },
    sectionHead(hidden ? "Hidden cards" : "Set up a card"),
    h("p", { class: "help" }, hidden ? "Restore a card to resume tracking its perks."
      : "Import benefits on your iPhone, start with an empty card, or choose a template. Check the fee and enrollment with your issuer."),
    h("div", { class: "rows" }, cards.map((card) => {
      const label = (card.nickname || card.name) + (card.mask ? " · ••" + card.mask : "");
      const picker = h("select", { "aria-label": "Template for " + label, value: summary.suggestedTemplates?.[card.id] || "" },
        h("option", { value: "" }, "Custom card"),
        templates.map(t => h("option", { value: t.id },
          (t.id.startsWith("copy:") ? "Copy " : "") + t.cardName + " · " + money(t.annualFee, { cents: false }))));
      const save = async (hide) => {
        const template = hide || hidden ? null : templates.find(t => t.id === picker.value);
        try {
          await postAction({
            type: "saveCardBenefitProfile",
            accountID: card.id,
            templateID: template?.id,
            cardName: template?.cardName || card.nickname || card.name,
            issuer: card.institution || template?.issuer || "Issuer",
            annualFee: summary.suggestedFees?.[card.id] || template?.annualFee || { minor: 0, currency: "USD" },
            applyTemplateDefaults: !!template,
            isOptedOut: hide,
          });
        } catch (error) { reportError(error, "Benefits"); }
      };
      return h("div", { class: "row" },
        h("div", { class: "grow" },
          h("div", { class: "row-title" }, label),
          h("div", { class: "cell-sub" }, card.institution, summary.suggestedFees?.[card.id]
            ? " · Billed fee " + money(summary.suggestedFees[card.id]) : "")),
        h("div", { class: "actions" },
          hidden ? null : picker,
          button(hidden ? "Restore" : "Track", { compact: true, kind: "primary", onclick: () => save(false) }),
          hidden ? null : button("Hide", { compact: true, kind: "quiet", onclick: () => save(true) })));
    })));
}

function alertsBanner(summary) {
  const refreshed = summary.refreshedToday || [];
  const missing = summary.missingCredits || [];
  const expiring = summary.expiringSoon || [];
  if (!refreshed.length && !missing.length && !expiring.length) return null;

  return h("section", { class: "card", "aria-label": "Benefit alerts" },
    refreshed.length ? h("p", { class: "t-callout" },
      tag("Refreshed today", "info"), " ",
      `${plural(refreshed.length, "perk")} reset today (${refreshed.slice(0, 3).map((s) => `${s.cardName} ${s.benefit.name}`).join(", ")}).`) : null,
    missing.length ? h("p", { class: "t-callout" },
      tag("Missing credit 14d+", "act"), " ",
      missing.map((s) => `${s.benefit.name} (${s.cardName})`).join(", ")) : null,
    expiring.length ? h("p", { class: "t-callout" },
      tag("Expiring soon", "watch"), " ",
      expiring.slice(0, 4).map((s) => `${s.benefit.name} · ${money(s.remaining, { cents: false })} (${s.daysLeft}d)`).join(" · ")) : null);
}

export default {
  title: "Benefits",
  mount(root) { this.root = root; this.load(); },
  refresh() { if (this.root) this.load(); },
  async load() {
    const root = this.root;
    if (!root) return;
    fill(root,
      pageHead({ eyebrow: "Card benefits & offers", title: "Loading benefits…", sub: "Tracking statement credits, annual fee ROI, and expiring perks." }),
      skeleton(4));
    try {
      const summary = await api("/v1/benefits");
      if (this.root !== root || !root.isConnected) return;
      this.render(summary);
    } catch (error) {
      if (this.root !== root || !root.isConnected) return;
      fill(root,
        pageHead({ eyebrow: "Card benefits & offers", title: "Card benefits" }),
        emptyState({ title: "Couldn't load card benefits.", body: error.message }));
    }
  },
  render(summary) {
    const profiles = summary.profiles || [];
    const offers = summary.offers || [];

    fill(this.root,
      pageHead({
        eyebrow: "Card benefits & offers",
        title: profiles.length ? summary.note : "Track your card perks.",
        sub: "See which credits you’ve used and which offers are expiring. Import from your issuer in the iPhone app.",
      }),
      h("div", { class: "grid-2" },
        statCard("Redeemed YTD", summary.totalRedeemedThisYear, `vs ${money(summary.totalAnnualFees, { cents: false })} in annual fees`),
        statCard("Active this cycle", summary.totalRemainingThisCycle, `Offers earned: ${money(summary.totalOffersSaved, { cents: false })}`)),
      alertsBanner(summary),
      setupSection(summary),
      ...profiles.map((card) => h("section", { class: "card", "aria-label": card.accountName },
        sectionHead(
          `${card.accountName}${card.mask ? ` ••${card.mask}` : ""}`,
          tag(`${money(card.redeemedThisYear, { cents: false })} / ${money(card.annualFee, { cents: false })} fee`,
            card.netFeeCoveredSoFar && card.netFeeCoveredSoFar.minor >= 0 ? "good" : "watch")),
        card.detectionNote ? h("p", { class: "help" }, card.detectionNote) : null,
        h("div", { class: "rows" }, (card.benefits || []).map(benefitRow)))),
      offers.length ? h("section", { class: "card", "aria-label": "Card offers" },
        sectionHead("Targeted card offers", tag(plural(offers.length, "offer"))),
        h("div", { class: "rows" }, offers.map((item) => {
          const o = item.offer;
          return h("div", { class: "row" },
            h("div", { class: "grow" },
              h("div", { class: "row-title" }, o.merchant, " ", tag(o.status, OFFER_TONE[o.status] || "")),
              h("div", { class: "cell-sub" }, [item.cardName, o.headline, o.expiresOn ? `expires ${dateShort(o.expiresOn)}` : null].filter(Boolean).join(" · "))),
            h("div", { class: "row-right" },
              h("span", { class: "amount num" }, item.earnedCredit && item.earnedCredit.minor > 0 ? `+${money(item.earnedCredit, { cents: false })}` : money(item.spentTowardOffer, { cents: false }))));
        }))) : null,
      setupSection(summary, true));
  },
};
