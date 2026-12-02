
var dbConn;

try {
    dbConn = DatabaseConnectionFactory.createDatabaseConnection(
        'net.sourceforge.jtds.jdbc.Driver',
        'jdbc:jtds:sqlserver://WIN-4QB35Q3O1P0/SMG;',
        'sa',
        'Bruhaas@2019'
    );

    var params = new java.util.ArrayList();

    params.add($('Patient_Name'));
    params.add($('NRIC'));
    params.add($('PatientDOB'));
    params.add($('Sex'));
    params.add($('ReferringPhysicianName'));
    params.add($('DateOfService'));
    params.add($('AccessionNumber'));
    params.add($('Studyperformed'));
    params.add($('report'));
    params.add($('SignedBy'));
    params.add($('Phone'));  // 11th parameter

    // Avoid logging patient-identifiable parameters.
    var expression = "EXEC SP_Import_Data_From_Mirth ?,?,?,?,?,?,?,?,?,?,?";

    var result = dbConn.executeUpdate(expression, params);

    // Check whether image has been received
    expression = "SELECT COUNT(1) FROM LeadStorageServer20_32.dbo.Study WHERE AccessionNumber='"
        + $('AccessionNumber') + "'";

    result = dbConn.executeCachedQuery(expression);

    while (result.next()) {
        if (result.getInt(1) == 0) {
            var smtpconn = SMTPConnectionFactory.createSMTPConnection();

            smtpconn.send(
                'robinsen@clicque.com, poongzy@bruhaas.com, itsupport@lifescanimaging.sg',
                '',
                'Patient Report Missing Image #' + $('AccessionNumber'),
                'Please resend image for ' + $('AccessionNumber')
                + ' to patient portal PACS. Missing images detected at '
                + DateUtil.getCurrentDate('yyyy/MM/dd HH:mm:ss')
            );
        }
    }

    // Retrieve available DICOM images
    var expression2 = "EXEC sp_GetAllAvailableDICOMImages '"
        + $('NRIC') + "','" + $('AccessionNumber') + "'";

    logger.info(expression2);

    var result2 = dbConn.executeCachedQuery(expression2);

    var count = 0;

    while (result2.next()) {
        var cmd = result2.getString('WinCommand');

        if (count == 0) {
            var cmd2 = result2.getString('ThumbnailCommand');

            java.lang.Runtime.getRuntime().exec(
                'C:\\TOOLS\\ClientIOCP.exe 127.0.0.1 8888 ' + cmd2
            );

            java.lang.Runtime.getRuntime().exec(
                'C:\\TOOLS\\ClientIOCP.exe 127.0.0.1 8888 '
                + result2.getString('ShaveCommand')
            );

            count++;
        }

        java.lang.Runtime.getRuntime().exec(
            'C:\\TOOLS\\ClientIOCP.exe 127.0.0.1 8888 ' + cmd
        );

        java.lang.Thread.sleep(50);
    }

} finally {
    if (dbConn) {
        dbConn.close();
    }
}
