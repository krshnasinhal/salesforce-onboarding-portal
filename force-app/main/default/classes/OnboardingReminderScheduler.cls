/**
 * Daily scheduled job: finds Onboarding_Task__c records that are still
 * "Not Started" and due in exactly 2 days, then emails each task's owner
 * (Assigned_To__c) one reminder listing all of their due-soon tasks.
 *
 * Schedule from Anonymous Apex as an admin, e.g.:
 *   String cronExpr = '0 0 6 * * ?'; // every day at 6:00 AM
 *   System.schedule('Onboarding Task Reminders', cronExpr, new OnboardingReminderScheduler());
 */
public with sharing class OnboardingReminderScheduler implements Schedulable {

    /**
     * Runs each time the scheduled job fires. Queries all Not Started tasks
     * due exactly 2 days from today and passes them to OnboardingEmailService,
     * which groups them into one email per assignee.
     *
     * @param ctx Schedulable context supplied by the platform (not used)
     */
    public void execute(SchedulableContext ctx) {
        Date reminderDate = Date.today().addDays(2);

        List<Onboarding_Task__c> dueSoonTasks = [
            SELECT Id, Name, Task_Type__c, Due_Date__c,
                   Assigned_To__c, Assigned_To__r.Name, Employee__r.Name
            FROM Onboarding_Task__c
            WHERE Status__c = 'Not Started'
              AND Due_Date__c = :reminderDate
              AND Assigned_To__c != null
            ORDER BY Employee__r.Name, Due_Date__c
        ];

        OnboardingEmailService.sendReminderEmails(dueSoonTasks);
    }
}
