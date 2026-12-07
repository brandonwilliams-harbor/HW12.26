USE [AAD]
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO






ALTER PROCEDURE [dbo].[usp_ww_tran_search_report]
	@in_tran_type			NVARCHAR(3),
	@in_tran_type2			NVARCHAR(3),
	@in_tran_type3			NVARCHAR(3),
	@in_tran_type4			NVARCHAR(3),
	@in_wh_id				NVARCHAR(10),
	@in_device_id			NVARCHAR(60),
	@in_employee_id			NVARCHAR(10),
	@in_fork				NVARCHAR(50),
	@out_sysshort			NVARCHAR(20)	OUTPUT,
	@out_deadlock_flag		INT				OUTPUT,
/*END OF COMMON INPUTS*/
	@in_hu_id			NVARCHAR(22),
	@in_control_number	NVARCHAR(30),
	@in_item_number		NVARCHAR(30),
	@in_search_employee	NVARCHAR(10),
	@in_start_date		DATETIME,
	@in_end_date		DATETIME,
	@in_location_id		NVARCHAR(50) = '%',
	@in_route    		NVARCHAR(50) = '%',
	@in_load    		NVARCHAR(50) = '%',
	@debug					INT = 0

AS
BEGIN
SET NOCOUNT ON;

/*****************************************************************************************************************************

 Description: Webwise Report; Sproc to display all the transactions given search criteria. 
		Page #168

 Version	Date		Initials	Repo        Notes
 -------	--------	--------	------      ---------------------------------------------------------------------------------------
 1.0		20170315	TTU			                Created
 2.0		20171019	KJD			                Added UPPER logic to allow for case insensitivity
 3.0		20180228	PJL			                Added host_tran_type to report SELECT statement
 4.0		20180301	PJL			                Added static uom_conversion_qty column
 5.0		20200622	BEW-HWF		              Added multiple tran type search 
 6.0		20221111	BEW-HWF		              Added end_tran_time to datetime search option 
 7.0		20240522	BEW-HWF		              Corrected bug with end_tran_date that I created with version 6.0
 8.0		20260731    FV          HW06      Changed result from 999 to 10000    
 9.0		20261203	NYK-HWF		HW12.26		    Added time functionality
 9.1		20261205	NYK-HWF		HW12.26		    Fixed time functionality

*****************************************************************Sample Call***************************************************
	EXEC [usp_ww_tran_search_report]
		@in_tran_type		= '361', 
		@in_tran_type2		= '370',
		@in_tran_type3		= '%',
		@in_tran_type4		= '%',
		@in_wh_id			= 'RDC',
		@in_device_id		= '%',
		@in_employee_id		= '%',
		@in_fork			= '%',
		@out_sysshort		= NULL,
		@out_deadlock_flag	= NULL,
	/*END OF COMMON INPUTS*/
		@in_hu_id			= '%',
		@in_control_number	= '%',
		@in_item_number		= '%',
		@in_search_employee	= '%',
		@in_start_date		= '05/19/2024',
		@in_end_date		= '05/22/2024',
		@in_location_id		= '%',
		@debug				= 0

******************************************************************************************************************************/
BEGIN TRY
	DECLARE @error_num NVARCHAR(MAX)
	DECLARE @error_msg NVARCHAR(MAX)

	/*WORKING VARS*/

	IF ISNULL(@in_location_id, '') = ''
	BEGIN
		SET @in_location_id = '%'
	END

	IF ISNULL(@in_hu_id, '') IN ('', 'NA')
	BEGIN
		SET @in_hu_id = '%'
	END

	IF ISNULL(@in_item_number, '') = ''
	BEGIN
		SET @in_item_number = '%'
	END

	IF ISNULL(@in_end_date, '') = ''
	BEGIN	
		SET @in_end_date = GETDATE() --TTU; for field link parameter passed from "License Plate Contents" - no date bounds
	END

	IF ISNULL(@in_start_date, '') = ''
	BEGIN
		SET @in_start_date = 01/01/1920 --TTU; for field link parameter passed from "License Plate Contents" - no date bounds
	END

	IF @debug > 0
	BEGIN 
		SELECT	@in_start_date AS 'in start'
			,	@in_end_date AS 'in end'
	END

	SELECT
		TOP 10000 -- 8.0 FV 7-16-26 Changed from 999 to 10000
		trn.tran_log_id,
		trn.tran_type,
		trn.[description],
		CONVERT(NVARCHAR(10),trn.start_tran_date,101) + '-' + CONVERT(NVARCHAR(10),trn.start_tran_time,108) start_tran_time,
		CONVERT(NVARCHAR(10),trn.end_tran_date,101) + '-' + CONVERT(NVARCHAR(10),trn.end_tran_time,108) end_tran_time,
		ISNULL (trn.employee_id, '') + '-' + ISNULL(emp.[name],trn.employee_id) AS employee_id,
		ISNULL(sec_emp.[name],trn.employee_id_2) employee_id_2,
		trn.control_number,
		trn.control_number_2,
		trn.line_number,
		trn.outside_id,
		trn.wh_id,
		trn.wh_id_2,
		trn.location_id,
		trn.location_id_2,
		trn.hu_id,
		trn.hu_id_2,
		trn.num_items,
		trn.item_number,
		itm.[description] AS itm_description,
		CASE WHEN itm.lot_control NOT IN ('S') THEN trn.lot_number END AS [lot_number],
		CASE itm.lot_control WHEN 'S' THEN trn.lot_number END AS [serial_number],
		'EA / 1' AS  uom_conversion_qty,
		trn.tran_qty,
		trn.uom,
		trn.verify_status,
		trn.routing_code,
		trn.return_disposition,
		trn.elapsed_time,
		trn.source_storage_type,
		trn.destination_storage_type,
		trn.generic_attribute_1,
		trn.generic_attribute_2,
		trn.generic_attribute_3,
		trn.generic_attribute_4,
		trn.generic_attribute_5,
		trn.generic_attribute_6,
		trn.generic_attribute_7,
		trn.generic_attribute_8,
		trn.generic_attribute_9,
		trn.generic_attribute_10,
		trn.generic_attribute_11,
		trn.sys_device,
		trn.comments,
		trn.calling_procedure,
		trn.generic_text1,
		trn.generic_text2,
		trn.generic_text3,
		trn.generic_text4,
		trn.generic_text5,
		trn.generic_float1,
		trn.generic_float2,
		trn.begin_qty,
		trn.end_qty,
		trn.variant_code,
		trn.order_number,
		trn.appointment_id,
		trn.po_number,
		trn.[zone],
		trn.pick_area,
		trn.shipment_id,
		trn.wave_id,
		trn.work_q_id,
		trn.parent_hu_id,
		trn.parent_hu_id_2,
		trn.host_tran_type,
		trn.dept,
		trn.load_id,
		trn.yard_id,
		trn.menu_process,
		trn.reason_code,
		trn.reason_description,
		trn.reason_type,
		o.stop_id --BEW 20191220
	FROM t_tran_log trn WITH (NOLOCK)
	LEFT OUTER JOIN t_employee emp WITH (NOLOCK)
		ON emp.id = trn.employee_id
		AND emp.wh_id = trn.wh_id
	LEFT OUTER JOIN t_employee sec_emp WITH (NOLOCK)
		ON sec_emp.id = trn.employee_id_2
		AND sec_emp.wh_id = trn.wh_id
	LEFT OUTER JOIN t_item_master itm WITH (NOLOCK)
		ON itm.item_number = trn.item_number
		AND itm.wh_id = trn.wh_id
	LEFT OUTER JOIN t_order o WITH (NOLOCK)
		ON o.order_number = trn.control_number
		AND o.wh_id = trn.wh_id 
	WHERE
		(@in_hu_id = '%' 
			OR UPPER(trn.hu_id) LIKE UPPER(@in_hu_id)
			OR UPPER(trn.hu_id_2) LIKE UPPER(@in_hu_id))
		AND (@in_tran_type  = '%'
			OR trn.tran_type IN (@in_tran_type, @in_tran_type2, @in_tran_type3, @in_tran_type4)) --BEW 20200618
		--9.0 start
		--AND end_tran_date BETWEEN @in_start_date AND @in_end_date  --BEW 20221111. --(7.0) Removed end_tran_date + end_tran_date from AND 
		AND CONVERT(NVARCHAR(10),trn.end_tran_date,101) + ' ' + CONVERT(NVARCHAR(10),trn.end_tran_time,108) between @in_start_date and @in_end_date --9.1
		--9.0 end
		AND (@in_item_number = '%'
			OR UPPER(trn.item_number) LIKE UPPER(@in_item_number))
		AND (@in_control_number = '%'
			OR UPPER(trn.control_number) LIKE UPPER(@in_control_number)
			OR UPPER(trn.control_number_2) LIKE UPPER(@in_control_number))
		AND (@in_search_employee = '%'
			OR trn.employee_id = @in_search_employee)
		AND (@in_location_id = '%'
			OR UPPER(trn.location_id) LIKE UPPER(@in_location_id)
			OR UPPER(trn.location_id_2) LIKE UPPER(@in_location_id))
		AND (@in_route = '%'
			OR UPPER(trn.routing_code) LIKE UPPER(@in_route)
			OR UPPER(trn.load_id)  LIKE UPPER(@in_route) + '-%')
		AND (@in_load = '%'
			OR UPPER(trn.load_id) LIKE UPPER(@in_load))
		AND trn.wh_id = @in_wh_id
	ORDER BY tran_log_id DESC
END TRY


BEGIN CATCH
	SELECT 
		@error_num = ERROR_NUMBER(),
		@error_msg = CONVERT(NVARCHAR, ERROR_NUMBER())+' '+ERROR_MESSAGE()

	IF @@TRANCOUNT > 0
	BEGIN
		ROLLBACK TRAN
	END

	SELECT @out_sysshort = LEFT('SQL Error ' + @error_num , 20)
	RAISERROR(@error_msg, 0, 1)

	IF @error_num = 1205	--Check for Deadlock
	BEGIN
		SET @out_deadlock_flag = 1
		RETURN
	END
	ELSE
	BEGIN
		RAISERROR(@error_msg,18,1)
		RETURN
	END
END CATCH

EXITLABEL:
	RETURN

END


GO
