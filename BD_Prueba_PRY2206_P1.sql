SHOW USER;


SET SERVEROUTPUT ON;

--DESC PARA OBTENER CLARAMENTE LOS DATOS QUE NECESITO TRABAJAR:
DESC CLIENTE;
DESC CREDITO_CLIENTE;
DESC CLIENTE_TODOSUMA;
DESC CUOTA_CREDITO_CLIENTE;



--CASO 1: TODOSUMA

DECLARE --parametros de entrada:
    v_run_param VARCHAR2(15) := :b_run_cliente;
    
    --tramos de dinero en el cual se haran los calculos:
    v_tramo1 NUMBER := :b_tramo1;
    v_tramo2 NUMBER := :b_tramo2;
    v_tramo3 NUMBER := :b_tramo3;
    
    v_peso_normal NUMBER := :b_peso_normal; --1200
    v_peso_extra_1 NUMBER := :b_peso_extra_1; --100
    v_peso_extra_2 NUMBER := :b_peso_extra_2; -- 300
    v_peso_extra_3 NUMBER := :b_peso_extra_3; --550
    
    --variables:
    v_anio_anterior NUMBER := EXTRACT(YEAR FROM SYSDATE) -1;
    v_monto_total NUMBER := 0;
    v_tramos_100k NUMBER := 0;
    v_pesos_normales NUMBER := 0;
    v_pesos_extras NUMBER := 0;
    v_total_pesos NUMBER := 0;
    
    --variables del cliente:
    v_nro_cliente cliente.nro_cliente%TYPE;
    v_run_cliente VARCHAR2(15);
    v_nombre_cliente VARCHAR2(50);
    v_tipo_cliente cliente.cod_tipo_cliente%TYPE;

BEGIN --obtencion de datos del cliente:
    SELECT nro_cliente,
           numrun || '-' || dvrun,
           pnombre || ' ' || appaterno,
           cod_tipo_cliente
    INTO v_nro_cliente,
         v_run_cliente,
         v_nombre_cliente,
         v_tipo_cliente
    FROM cliente
    WHERE numrun || '-' || dvrun = v_run_param;
    
    SELECT NVL(SUM(monto_solicitado), 0)
    INTO v_monto_total
    FROM credito_cliente
    WHERE nro_cliente = v_nro_cliente
        AND EXTRACT(YEAR FROM fecha_solic_cred) = v_anio_anterior;
        
    --CALCULAR CANTIDAD DE TRAMOS DE 100.000
    v_tramos_100k := TRUNC(v_monto_total / 100000);
    
    --CALCULAR PESOS NORMALES
    v_pesos_normales := v_tramos_100k * v_peso_normal;
    
    --PESOS EXTRA PARA INDEPENDIENTES:
    IF v_tipo_cliente = 'INDEPENDIENTE' THEN
        IF v_monto_total < v_tramo1 THEN
            v_pesos_extras := v_tramos_100k * v_peso_extra_1;
        ELSIF v_monto_total <= v_tramo2 THEN
            v_pesos_extras := v_tramos_100k * v_peso_extra_2;
        ELSE
            v_pesos_extras := v_tramos_100k * v_peso_extra_3;
        END IF;
    ELSE
        v_pesos_extras := 0;
    END IF;
    
    --TOTAL DE PESOS TODOSUMA
    v_total_pesos := v_pesos_normales + v_pesos_extras;
    
    --insertar los resultados en la tabla cliente_todosuma:
    INSERT INTO cliente_todosuma (
        nro_cliente,
        run_cliente,
        nombre_cliente,
        tipo_cliente,
        monto_solic_creditos,
        monto_pesos_todosuma
    )
    VALUES (
        v_nro_cliente,
        v_run_cliente,
        v_nombre_cliente,
        v_tipo_cliente,
        v_monto_total,
        v_total_pesos
    );
    
    COMMIT;
    
END;
/


--CASO 2: cuotas y postergaciones de credito

DECLARE --PARAMETROS DE ENTRADA
    v_nro_cliente NUMBER := :b_nro_cliente;
    v_nro_solic_credito NUMBER := :b_nro_solic_credito;
    v_cant_cuotas NUMBER := :b_cant_cuotas;

    --variables
    v_cod_credito NUMBER;
    v_interes NUMBER := 0;
    v_max_cuotas NUMBER := 0;
    v_ultima_cuota NUMBER;
    v_fecha_ult_venc DATE;
    v_valor_ult_cuota NUMBER;
    v_contador NUMBER := 1;
    v_anio_anterior NUMBER := EXTRACT(YEAR FROM SYSDATE) - 1;
    v_total_creditos_ant NUMBER := 0;
    
BEGIN --obtener tipo de credito
    SELECT cod_credito
    INTO v_cod_credito
    FROM credito_cliente
    WHERE nro_solic_credito = v_nro_solic_credito
      AND nro_cliente = v_nro_cliente;
    
    --
    --tipo de interes segun credito
    IF v_cod_credito = 1 THEN
        v_max_cuotas := 2;
        IF v_cant_cuotas = 1 THEN
            v_interes := 0; -- 0% de interes
        ELSE
            v_interes := 0.005; -- 0,5% de interes
        END IF;

    ELSIF v_cod_credito = 2 THEN
        v_max_cuotas := 1;
        v_interes := 0.01; -- 1% de interes

    ELSIF v_cod_credito = 3 THEN
        v_max_cuotas := 1;
        v_interes := 0.02; --2% de interes
    END IF;
    
    --validacion de cuotas maximoas:
    IF v_cant_cuotas > v_max_cuotas THEN
        RAISE_APPLICATION_ERROR(-20001,
        'Cantidad de cuotas excede el máximo permitido para este crédito');
    END IF;
    
    --obtener la ultima cuota:
    SELECT nro_cuota,
           fecha_venc_cuota,
           valor_cuota
    INTO v_ultima_cuota,
         v_fecha_ult_venc,
         v_valor_ult_cuota
    FROM cuota_credito_cliente
    WHERE nro_solic_credito = v_nro_solic_credito
      AND nro_cuota = (
          SELECT MAX(nro_cuota)
          FROM cuota_credito_cliente
          WHERE nro_solic_credito = v_nro_solic_credito
      );

    --generacion de nuevas cuotas:
    WHILE v_contador <= v_cant_cuotas LOOP

        INSERT INTO cuota_credito_cliente (
            nro_solic_credito,
            nro_cuota,
            fecha_venc_cuota,
            valor_cuota,
            fecha_pago_cuota,
            monto_pagado,
            saldo_por_pagar,
            cod_forma_pago
        )
        VALUES (
            v_nro_solic_credito,
            v_ultima_cuota + v_contador,
            ADD_MONTHS(v_fecha_ult_venc, v_contador),
            v_valor_ult_cuota + (v_valor_ult_cuota * v_interes),
            NULL,
            NULL,
            NULL,
            NULL
        );

        v_contador := v_contador + 1;
    END LOOP;

    --verificacion de creditos previos:
    SELECT COUNT(*)
    INTO v_total_creditos_ant
    FROM credito_cliente
    WHERE nro_cliente = v_nro_cliente
      AND EXTRACT(YEAR FROM fecha_solic_cred) = v_anio_anterior;

    --condonar la ultima letra del credito:
    IF v_total_creditos_ant > 1 THEN
        UPDATE cuota_credito_cliente
        SET fecha_pago_cuota = fecha_venc_cuota,
            monto_pagado = valor_cuota
        WHERE nro_solic_credito = v_nro_solic_credito
          AND nro_cuota = v_ultima_cuota;
    END IF;

    COMMIT;

END;
/