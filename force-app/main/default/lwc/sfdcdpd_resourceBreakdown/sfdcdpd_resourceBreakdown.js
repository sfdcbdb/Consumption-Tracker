import { LightningElement, api } from "lwc";
import { loadScript } from "lightning/platformResourceLoader";
import chartJs from "@salesforce/resourceUrl/sfdcdpd_ChartJs";

const COLORS = [
    "rgba(1, 118, 211, 0.8)",
    "rgba(4, 132, 75, 0.8)",
    "rgba(234, 0, 30, 0.8)",
    "rgba(255, 183, 27, 0.8)",
    "rgba(112, 77, 192, 0.8)",
    "rgba(27, 150, 255, 0.8)",
    "rgba(116, 116, 116, 0.8)",
];

export default class Sfdcdpd_resourceBreakdown extends LightningElement {
    @api breakdownData = [];
    chartInitialized = false;
    chart;

    columns = [
        { label: "Resource Type", fieldName: "resourceType" },
        {
            label: "Credits",
            fieldName: "formattedCredits",
            type: "text",
            cellAttributes: { alignment: "right" },
        },
        {
            label: "% of Total",
            fieldName: "percentage",
            type: "text",
            cellAttributes: { alignment: "right" },
        },
    ];

    get hasData() {
        return this.breakdownData && this.breakdownData.length > 0;
    }

    get tableData() {
        if (!this.breakdownData) return [];
        const total = this.breakdownData.reduce((sum, item) => sum + (item.credits || 0), 0);
        return this.breakdownData.map((item) => ({
            resourceType: item.resourceType,
            formattedCredits: (item.credits || 0).toLocaleString(),
            percentage: total > 0 ? ((item.credits / total) * 100).toFixed(1) + "%" : "0%",
        }));
    }

    renderedCallback() {
        if (this.chartInitialized || !this.hasData) {
            return;
        }
        this.chartInitialized = true;

        loadScript(this, chartJs)
            .then(() => this.renderChart())
            .catch((error) => console.error("Error loading Chart.js", error));
    }

    renderChart() {
        const canvas = this.template.querySelector("canvas");
        if (!canvas || !window.Chart || !this.hasData) return;

        if (this.chart) {
            this.chart.destroy();
        }

        const labels = this.breakdownData.map((d) => d.resourceType);
        const data = this.breakdownData.map((d) => d.credits || 0);

        const ctx = canvas.getContext("2d");
        this.chart = new window.Chart(ctx, {
            type: "doughnut",
            data: {
                labels,
                datasets: [
                    {
                        data,
                        backgroundColor: COLORS.slice(0, data.length),
                        borderWidth: 2,
                    },
                ],
            },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                plugins: {
                    legend: { position: "bottom" },
                    tooltip: {
                        callbacks: {
                            label: (context) => {
                                const val = context.parsed;
                                const total = context.dataset.data.reduce((a, b) => a + b, 0);
                                const pct = ((val / total) * 100).toFixed(1);
                                return `${context.label}: ${val.toLocaleString()} credits (${pct}%)`;
                            },
                        },
                    },
                },
            },
        });
    }
}
