/**
 * Keeps task due dates in step with the Employee's Joining Date.
 *
 * When a start date slips, every task that isn't Completed moves by the same
 * number of days. Shifting (rather than recalculating from the template) keeps
 * any due date HR adjusted by hand in the same position relative to the start
 * date, and works even if the template has changed since the tasks were created.
 */
public with sharing class OnboardingDueDateService {

    /**
     * Moves the due date of every open (not Completed) task of each Employee
     * by that Employee's number of days. Completed tasks keep their history.
     *
     * @param dayShiftByEmployee Employee Id -> days to move (negative = earlier)
     */
    public static void shiftDueDates(Map<Id, Integer> dayShiftByEmployee) {
        Map<Id, Integer> shifts = new Map<Id, Integer>();
        for (Id employeeId : dayShiftByEmployee.keySet()) {
            Integer days = dayShiftByEmployee.get(employeeId);
            if (days != null && days != 0) {
                shifts.put(employeeId, days);
            }
        }
        if (shifts.isEmpty()) {
            return;
        }

        List<Onboarding_Task__c> tasks = [
            SELECT Id, Employee__c, Due_Date__c
            FROM Onboarding_Task__c
            WHERE Employee__c IN :shifts.keySet()
              AND Status__c != 'Completed'
              AND Due_Date__c != null
        ];
        // Update only the field that changes (the queried Employee__c master-detail
        // can't be edited, so sending it back would fail the permission check).
        List<Onboarding_Task__c> toUpdate = new List<Onboarding_Task__c>();
        for (Onboarding_Task__c t : tasks) {
            toUpdate.add(new Onboarding_Task__c(
                Id = t.Id,
                Due_Date__c = t.Due_Date__c.addDays(shifts.get(t.Employee__c))
            ));
        }
        if (!toUpdate.isEmpty()) {
            // System mode: an automatic consequence of the Joining Date edit the user just made.
            update as system toUpdate;
        }
    }
}
