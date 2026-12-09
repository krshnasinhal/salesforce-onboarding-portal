/**
 * Sends the onboarding email notifications to each task's owner
 * (Onboarding_Task__c.Assigned_To__c: the HR, IT or Manager user responsible):
 *  1. "Tasks assigned" - when tasks are created or reassigned.
 *  2. "Reminder"       - from OnboardingReminderScheduler, for tasks still
 *                        Not Started and due in 2 days.
 *
 * Emails are grouped: each recipient gets ONE email listing all of their
 * tasks in the batch, instead of one email per task. The generator inserts
 * all of a new hire's tasks in a single DML statement, so a hire with
 * 10 tasks produces one email per assignee, not 10.
 *
 * Emails are addressed with setTargetObjectId(userId), which does not count
 * against the org's daily single-email limit.
 */
public with sharing class OnboardingEmailService {

    /** Emails built in this transaction; lets tests check grouping without sending. */
    @TestVisible
    private static List<Messaging.SingleEmailMessage> sentEmails = new List<Messaging.SingleEmailMessage>();

    /**
     * When true, no emails are sent. For data migrations and backfill scripts
     * that update many tasks at once and shouldn't notify anyone.
     */
    public static Boolean suppressEmails = false;

    /**
     * Emails each assignee one summary of the given tasks assigned to them.
     * Re-queries the tasks to load the assignee and employee names.
     *
     * @param tasks Newly created or reassigned Onboarding_Task__c records
     */
    public static void sendTaskAssignedEmails(List<Onboarding_Task__c> tasks) {
        if (tasks == null || tasks.isEmpty()) {
            return;
        }
        List<Onboarding_Task__c> withDetails = [
            SELECT Id, Name, Task_Type__c, Due_Date__c, Assigned_To__c, Assigned_To__r.Name, Employee__r.Name
            FROM Onboarding_Task__c
            WHERE Id IN :tasks AND Assigned_To__c != null
            ORDER BY Employee__r.Name, Due_Date__c
        ];
        send(buildDigests(
            withDetails,
            'New onboarding task assigned to you',
            'New onboarding tasks assigned to you',
            'The following onboarding tasks have been assigned to you:'
        ));
    }

    /**
     * Emails each assignee one reminder listing their tasks that are due soon.
     * The caller must query Name, Task_Type__c, Due_Date__c, Assigned_To__c,
     * Assigned_To__r.Name and Employee__r.Name.
     *
     * @param tasks Onboarding_Task__c records due in 2 days
     */
    public static void sendReminderEmails(List<Onboarding_Task__c> tasks) {
        if (tasks == null || tasks.isEmpty()) {
            return;
        }
        send(buildDigests(
            tasks,
            'Reminder: onboarding task due in 2 days',
            'Reminder: onboarding tasks due in 2 days',
            'These onboarding tasks are still Not Started and are due in 2 days:'
        ));
    }

    /**
     * Groups tasks by assignee and builds one email per assignee.
     *
     * @param tasks          Tasks with assignee and employee fields loaded
     * @param subjectSingle  Subject when the recipient has one task
     * @param subjectPlural  Subject when the recipient has several (count is appended)
     * @param intro          First line of the email body
     * @return One email per distinct assignee
     */
    private static List<Messaging.SingleEmailMessage> buildDigests(
        List<Onboarding_Task__c> tasks, String subjectSingle, String subjectPlural, String intro
    ) {
        Map<Id, List<Onboarding_Task__c>> tasksByAssignee = new Map<Id, List<Onboarding_Task__c>>();
        for (Onboarding_Task__c t : tasks) {
            if (t.Assigned_To__c == null) {
                continue;
            }
            if (!tasksByAssignee.containsKey(t.Assigned_To__c)) {
                tasksByAssignee.put(t.Assigned_To__c, new List<Onboarding_Task__c>());
            }
            tasksByAssignee.get(t.Assigned_To__c).add(t);
        }

        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
        for (Id assigneeId : tasksByAssignee.keySet()) {
            List<Onboarding_Task__c> assigneeTasks = tasksByAssignee.get(assigneeId);
            String name = assigneeTasks[0].Assigned_To__r != null ? assigneeTasks[0].Assigned_To__r.Name : '';

            String body = 'Hi ' + name + ',\n\n' + intro + '\n\n';
            for (Onboarding_Task__c t : assigneeTasks) {
                body += '- ' + t.Name
                      + ' (' + t.Task_Type__c + ') for '
                      + (t.Employee__r != null ? t.Employee__r.Name : 'a new hire')
                      + ', due ' + (t.Due_Date__c != null ? t.Due_Date__c.format() : 'N/A') + '\n';
            }
            body += '\nPlease review them in Salesforce.';

            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setTargetObjectId(assigneeId);
            mail.setSaveAsActivity(false); // required when emailing a User
            mail.setSubject(assigneeTasks.size() == 1
                ? subjectSingle + ': ' + assigneeTasks[0].Name
                : subjectPlural + ' (' + assigneeTasks.size() + ')');
            mail.setPlainTextBody(body);
            emails.add(mail);
        }
        return emails;
    }

    /**
     * Sends the given emails in a single call. Does nothing for an empty list
     * or when suppressEmails is set, and skips the real send during tests.
     *
     * @param emails Emails to send
     */
    private static void send(List<Messaging.SingleEmailMessage> emails) {
        if (emails.isEmpty() || suppressEmails) {
            return;
        }
        sentEmails.addAll(emails);
        if (!Test.isRunningTest()) {
            Messaging.sendEmail(emails, false);
        }
    }
}
