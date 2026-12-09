/**
 * Maintains Apex managed sharing on Employee__c.
 *
 * Employee__c is Private. HR sees every Employee through the
 * "Share with Onboarding HR" sharing rule. Everyone else only gets Read
 * access to the specific Employees they are involved with:
 *  - the Employee's Manager
 *  - every user assigned an Onboarding Task for that Employee
 *
 * Onboarding_Task__c is Controlled by Parent with "Read on master is enough
 * to write", so this Read share is what lets an assignee see and complete
 * their tasks without seeing anyone else's new hires.
 *
 * Declared "without sharing", with all DML in system mode, on purpose:
 * creating and deleting share rows is a system operation. The HR user or Manager whose edit triggered the
 * recalculation does not own the Employee record and could not manage its
 * shares themselves.
 */
public without sharing class EmployeeSharingService {

    /** Apex sharing reason used for every share this class creates. */
    @TestVisible
    private static final String ROW_CAUSE = Schema.Employee__Share.RowCause.Onboarding_Participant__c;

    /**
     * Rebuilds the onboarding shares for the given Employees: removes the
     * existing Onboarding_Participant shares and re-creates them from the
     * current Manager and task assignees. Recalculating from scratch means a
     * replaced Manager or reassigned task automatically loses access.
     * Owners and inactive users are skipped (Salesforce rejects shares for them).
     *
     * @param employeeIds Ids of Employees to recalculate
     */
    public static void recalculate(Set<Id> employeeIds) {
        if (employeeIds == null || employeeIds.isEmpty()) {
            return;
        }

        delete as system [
            SELECT Id FROM Employee__Share
            WHERE ParentId IN :employeeIds AND RowCause = :ROW_CAUSE
        ];

        Map<Id, Set<Id>> userIdsByEmployee = new Map<Id, Set<Id>>();
        Set<Id> allUserIds = new Set<Id>();
        for (Employee__c emp : [
            SELECT Id, OwnerId, Manager__c,
                   (SELECT Assigned_To__c FROM Onboarding_Tasks__r WHERE Assigned_To__c != null)
            FROM Employee__c
            WHERE Id IN :employeeIds
        ]) {
            Set<Id> userIds = new Set<Id>();
            if (emp.Manager__c != null) {
                userIds.add(emp.Manager__c);
            }
            for (Onboarding_Task__c t : emp.Onboarding_Tasks__r) {
                userIds.add(t.Assigned_To__c);
            }
            userIds.remove(emp.OwnerId); // the owner already has full access
            userIdsByEmployee.put(emp.Id, userIds);
            allUserIds.addAll(userIds);
        }

        Set<Id> activeUserIds = new Map<Id, User>([
            SELECT Id FROM User WHERE Id IN :allUserIds AND IsActive = true
        ]).keySet();

        List<Employee__Share> shares = new List<Employee__Share>();
        for (Id employeeId : userIdsByEmployee.keySet()) {
            for (Id userId : userIdsByEmployee.get(employeeId)) {
                if (activeUserIds.contains(userId)) {
                    shares.add(new Employee__Share(
                        ParentId = employeeId,
                        UserOrGroupId = userId,
                        AccessLevel = 'Read',
                        RowCause = ROW_CAUSE
                    ));
                }
            }
        }
        if (!shares.isEmpty()) {
            // Partial success: a share for a user who has no access to the
            // Employee object at all (no permission set) is rejected by the
            // platform. That user couldn't open the record anyway, so skip
            // them rather than block HR from saving the Employee.
            for (Database.SaveResult sr : Database.insert(shares, false, AccessLevel.SYSTEM_MODE)) {
                if (!sr.isSuccess()) {
                    System.debug(LoggingLevel.WARN, 'Employee share skipped: ' + sr.getErrors()[0].getMessage());
                }
            }
        }
    }
}
