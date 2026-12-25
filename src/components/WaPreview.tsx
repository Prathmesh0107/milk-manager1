import { useTranslation } from 'react-i18next';
/** Shows the exact message text. Looking at it opens nothing and changes no status. */
export default function WaPreview({ message, demo }: { message: string; demo: boolean }) {
  const { t } = useTranslation();
  return (<div className="space-y-1">
    <details><summary className="flex min-h-[44px] cursor-pointer items-center text-sm font-medium text-brand-dark">{t('ui.acct.waPreview')}</summary>
      <p className="whitespace-pre-wrap break-words rounded-xl bg-neutral-50 p-3 text-sm" data-testid="wa-preview">{message}</p></details>
    {demo && <p className="text-sm text-amber-800">{t('ui.acct.waDemo')}</p>}</div>);
}
