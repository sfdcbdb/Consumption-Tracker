import { LightningElement, wire } from "lwc";
import getDashboardSummary from "@salesforce/apex/sfdcdpd_DashboardController.getDashboardSummary";

const DEFAULT_ANNUAL_BUDGET = 500000;

export default class Sfdcdpd_consumptionApp extends LightningElement {
    summary;
    error;
    annualBudget = DEFAULT_ANNUAL_BUDGET;

    @wire(getDashboardSummary)
    wiredSummary({ error, data }) {
        if (data) {
            this.summary = data;
            this.error = undefined;
        } else if (error) {
            this.error = error;
            this.summary = undefined;
        }
    }

    get formattedCreditsToday() {
        if (!this.summary) return "—";
        return this.formatNumber(this.summary.creditsToday);
    }

    get formattedCreditsMonth() {
        if (!this.summary) return "—";
        return this.formatNumber(this.summary.creditsThisMonth);
    }

    get budgetPercentage() {
        if (!this.summary) return "—";
        const pct = (this.summary.creditsThisMonth / this.annualBudget) * 100;
        return pct.toFixed(1);
    }

    get activeAlerts() {
        return this.summary ? this.summary.activeAlerts : 0;
    }

    get alertStatClass() {
        const base = "stat-card";
        return this.activeAlerts > 0 ? `${base} stat-card--alert` : base;
    }

    get breakdownData() {
        return this.summary ? this.summary.breakdown : [];
    }

    formatNumber(value) {
        if (value == null) return "0";
        return new Intl.NumberFormat("en-US", {
            maximumFractionDigits: 0,
        }).format(value);
    }
}
