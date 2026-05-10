/**
 * Scheduled Apex job that periodically collects Data Cloud consumption data
 * and feeds it into the anomaly detection engine.
 *
 * Schedule hourly:
 *   System.schedule('Consumption Tracker - Hourly', '0 0 * * * ?', new sfdcdpd_ConsumptionScheduler());
 */
public with sharing class sfdcdpd_ConsumptionScheduler implements Schedulable {

    public void execute(SchedulableContext ctx) {
        System.enqueueJob(new sfdcdpd_ConsumptionCollector());
    }
}
