import {Unzip,Zip,ZipPassThrough} from 'npm:fflate@0.8.2';
import {createSeaFormulaHandler} from '../export-shipment-excel/sea-formula-handler.mjs';
import {prepareSeaFormulas} from '../export-shipment-excel/workbook-formula-checks.mjs';

Deno.serve(createSeaFormulaHandler({
  serviceKey:Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
  Unzip,Zip,ZipPassThrough,prepareSeaFormulas,
}));
